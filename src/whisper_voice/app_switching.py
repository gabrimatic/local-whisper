# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Switching mixin: engine and backend switching with rollback."""

import threading
import time

from .backends import BACKEND_REGISTRY
from .config import get_config
from .engines import ENGINE_REGISTRY
from .engines.download_progress import ProgressReporter
from .engines.model_store import DownloadCanceled, DownloadError
from .engines.status import (
    engine_model_spec,
    ensure_model_spec_cached,
    remove_engine_cache,
    tts_model_specs,
)
from .engines.whisperkit_runtime import require_whisperkit_cli
from .grammar import Grammar
from .transcriber import Transcriber
from .tts_processor import TTSProcessor
from .utils import log

# How long a model change waits for a dictation in progress to finish before
# it swaps engines.
_SWAP_WAIT_SECONDS = 180.0


def _engine_display_name(engine_id: str) -> str:
    info = ENGINE_REGISTRY.get(engine_id)
    return info.name if info else engine_id


class EngineSetupError(RuntimeError):
    """A switch failed for a reason already worded for the user.

    The message is shown as-is instead of being reinterpreted as a download
    or network failure.
    """


class SwitchingMixin:
    """Handles in-process engine and grammar backend switching."""

    # ------------------------------------------------------------------
    # Engine / backend switching
    # ------------------------------------------------------------------

    def _register_download_cancel(self, target_id: str, event: threading.Event) -> None:
        lock = getattr(self, "_download_cancel_lock", None)
        events = getattr(self, "_download_cancel_events", None)
        if lock is None or events is None:
            return
        with lock:
            events[target_id] = event

    def _clear_download_cancel(self, target_id: str, event: threading.Event) -> None:
        lock = getattr(self, "_download_cancel_lock", None)
        events = getattr(self, "_download_cancel_events", None)
        if lock is None or events is None:
            return
        with lock:
            if events.get(target_id) is event:
                events.pop(target_id, None)

    def _cancel_download(self, target_id: str):
        """Cancel an active Settings-triggered model download."""
        lock = getattr(self, "_download_cancel_lock", None)
        events = getattr(self, "_download_cancel_events", None)
        event = None
        if lock is not None and events is not None:
            with lock:
                event = events.get(target_id)
        if event is None:
            log(f"No active download to cancel for {target_id}", "INFO")
            return
        event.set()
        log(f"Cancel requested for {target_id} download", "INFO")

    def _begin_engine_swap(self) -> bool:
        """Take the pipeline for the unload/load step.

        A download can run for minutes, so the pipeline is NOT held during it:
        dictation keeps working on the current engine. Only the swap itself
        needs exclusivity, and it waits for a dictation in progress to finish.
        """
        deadline = time.monotonic() + _SWAP_WAIT_SECONDS
        while True:
            with self._state_lock:
                if not self._busy and not self.recorder.recording:
                    self._busy = True
                    self._settings_operation_active = True
                    return True
            if time.monotonic() >= deadline:
                return False
            time.sleep(0.2)

    def _end_engine_swap(self) -> None:
        with self._state_lock:
            self._settings_operation_active = False
            self._busy = False

    def _rollback_engine_config(self, rollback_config) -> None:
        """Put back a model/locale setting that was saved before a failed switch."""
        if rollback_config is None:
            return
        from .config import update_config_field

        section, key, old_value = rollback_config
        # old_value can be None when the previous value couldn't be captured;
        # writing it would serialize the literal string "None" into config.toml.
        if old_value is None:
            log(f"Config rollback skipped for {section}.{key}: no previous value captured", "WARN")
            return
        try:
            update_config_field(section, key, old_value)
            self.config = get_config()
        except Exception as rollback_err:
            log(f"Config rollback failed: {rollback_err}", "ERR")

    def _engines_that_failed_to_load(self) -> set:
        """Engines whose model was on disk but did not load in this run."""
        failed = getattr(self, "_failed_load_engines", None)
        if failed is None:
            failed = self._failed_load_engines = set()
        return failed

    def _switch_engine(
        self,
        engine_name: str,
        rollback_config: tuple[str, str, object] | None = None,
        repair: bool = False,
    ):
        """Switch transcription engine in-process with rollback on failure.

        ``repair`` checks the files of a model that is on disk and fetches the
        damaged ones again before loading. It is on for "Try again", and for
        the next attempt after a model failed to load.

        Order of work:
          1. Check what can be checked without touching the working engine
             (CLI present, server reachable, Apple asset installable).
          2. Download the model if needed. Dictation keeps working on the
             current engine the whole time; the download can be canceled.
          3. Swap: unload the old engine, load the new one. If that fails the
             old engine is restored.

        Every exit path re-sends the config snapshot and engine statuses, so a
        client never keeps showing a choice the service did not make.
        """
        switch_lock = self._engine_switch_lock
        if not switch_lock.acquire(blocking=False):
            log("Cannot switch engine: another model change is in progress", "WARN")
            self._rollback_engine_config(rollback_config)
            self._send_state_error("Another model change is still running. Try again when it finishes.")
            self._send_config_snapshot()
            self._send_engines_status()
            return

        repair = (
            repair
            or engine_name in self._engines_that_failed_to_load()
            # The engine in use did not load when the service started.
            or (
                bool(getattr(self, "_engine_problem", ""))
                and engine_name == self.config.transcription.engine
            )
        )
        reporter: ProgressReporter | None = None
        cancel_event = threading.Event()
        cancel_registered = False
        swap_held = False
        old_unloaded = False
        old_transcriber = self.transcriber
        new_name = _engine_display_name(engine_name)

        def _status(text: str):
            self._current_status = text
            self._send_state_update("idle", status_text=text)

        try:
            if engine_name not in ENGINE_REGISTRY:
                raise EngineSetupError(f"Unknown engine: {engine_name}")

            self._switching_to = engine_name
            self._send_engines_status()
            old_name = _engine_display_name(self.config.transcription.engine)

            if engine_name == "whisperkit":
                _status("Checking WhisperKit CLI...")
                try:
                    require_whisperkit_cli()
                except RuntimeError as exc:
                    raise EngineSetupError(str(exc)) from None

            if engine_name == "remote":
                # Prove the address, key and model before giving up the
                # working local engine.
                from .engines.remote import RemoteEngine

                _status("Checking the remote server...")
                probe_engine = RemoteEngine()
                try:
                    probe = probe_engine.probe()
                finally:
                    probe_engine.close()
                if not probe.ok:
                    raise EngineSetupError(probe.message)

            if engine_name == "apple_speech":
                from .engines.apple_speech import AppleSpeechEngine
                from .engines.status import engine_model_status

                if not engine_model_status("apple_speech").get("downloaded", False):
                    _status("Preparing Apple SpeechTranscriber model...")
                    reporter = ProgressReporter(engine_name, self.ipc.send)
                    reporter.phase("preparing", kind="download")
                    preflight = AppleSpeechEngine()
                    if not preflight.start(on_progress=reporter.fraction):
                        raise EngineSetupError(
                            preflight.last_error
                            or "Apple SpeechTranscriber could not install its language model."
                        )
                    preflight.close()

            try:
                spec = engine_model_spec(engine_name)
            except ValueError as exc:
                raise EngineSetupError(str(exc)) from None

            if spec is not None:
                new_name = spec.label
                reporter = reporter or ProgressReporter(engine_name, self.ipc.send)
                if spec.load_path is None:
                    self._register_download_cancel(engine_name, cancel_event)
                    cancel_registered = True
                    _status(f"Downloading {new_name}...")
                    reporter.phase("preparing", kind="download")
                    try:
                        ensure_model_spec_cached(
                            spec,
                            cancel_event=cancel_event,
                            on_progress=reporter.bytes,
                        )
                    except DownloadCanceled:
                        message = f"{new_name} download canceled."
                        reporter.finish(error=message, phase="canceled")
                        reporter = None
                        self._rollback_engine_config(rollback_config)
                        _status(message)
                        return
                    except DownloadError as exc:
                        raise EngineSetupError(str(exc)) from None
                    finally:
                        self._clear_download_cancel(engine_name, cancel_event)
                        cancel_registered = False
                elif repair:
                    self._register_download_cancel(engine_name, cancel_event)
                    cancel_registered = True
                    _status(f"Checking {new_name}...")
                    reporter.phase("preparing", kind="download")
                    try:
                        ensure_model_spec_cached(
                            spec,
                            cancel_event=cancel_event,
                            on_progress=reporter.bytes,
                            repair=True,
                        )
                    except DownloadCanceled:
                        message = f"{new_name} download canceled."
                        reporter.finish(error=message, phase="canceled")
                        reporter = None
                        self._rollback_engine_config(rollback_config)
                        _status(message)
                        return
                    except DownloadError as exc:
                        # The files could not be checked (offline, for one).
                        # Load what is on disk; its own error is the answer.
                        log(f"Could not check the {new_name} files: {exc}", "WARN")
                    finally:
                        self._clear_download_cancel(engine_name, cancel_event)
                        cancel_registered = False

            # Loading is not cancelable inside the model runtimes, so cancel
            # is only offered while bytes are moving.
            if reporter is not None:
                reporter.phase("warming", kind="load")
            _status(f"Loading {new_name}...")

            if not self._begin_engine_swap():
                raise EngineSetupError(
                    "A dictation is still running. Try the model change again in a moment."
                )
            swap_held = True

            if old_transcriber is not None:
                try:
                    old_transcriber.close()
                    old_unloaded = True
                except Exception as e:
                    log(f"Unload warning for {old_name}: {e}", "WARN")

            new_transcriber = Transcriber(engine_id=engine_name)
            if not new_transcriber.start(allow_download=False):
                self._engines_that_failed_to_load().add(engine_name)
                raise EngineSetupError(
                    new_transcriber.last_error or f"{new_name} could not be started."
                )

            from .config import update_config_field

            update_config_field("transcription", "engine", engine_name)
            self.config = get_config()
            self.transcriber = new_transcriber
            self._models_loaded = True
            self._engine_problem = ""
            self._engines_that_failed_to_load().discard(engine_name)
            self._last_model_use = time.time()
            if reporter is not None:
                reporter.finish()
                reporter = None
            self._current_status = "Ready"
            self._send_state_update("idle", status_text="Ready")
            log(f"Switched engine to {engine_name}", "OK")

        except Exception as e:
            friendly = str(e) if isinstance(e, EngineSetupError) else f"{new_name} could not be used: {e}"
            log(f"Engine switch failed: {friendly}", "ERR")
            if reporter is not None:
                reporter.finish(error=friendly)
                reporter = None

            # Settings first: the restore below must load the model that was
            # working, not the one that just failed.
            self._rollback_engine_config(rollback_config)

            if old_unloaded:
                restored_ok = False
                try:
                    restored = Transcriber(engine_id=self.config.transcription.engine)
                    if restored.start(allow_download=False):
                        self.transcriber = restored
                        self._models_loaded = True
                        restored_ok = True
                        log("Rollback: previous engine restored", "OK")
                    else:
                        self.transcriber = restored
                except Exception as restore_err:
                    log(f"Rollback failed: {restore_err}", "ERR")
                if not restored_ok:
                    # Leave a transcriber object that the next dictation will
                    # try to load again instead of a closed one that claims
                    # to be loaded.
                    self._models_loaded = False

            # An error phase (not an idle status line) so the menu latches the
            # reason and Settings stops its "Switching" state at once.
            self._send_state_error(friendly)

            def _reset():
                time.sleep(4)
                if not self._busy and not self.recorder.recording and self._current_status == friendly:
                    self._current_status = "Ready"
                    self._send_state_update("idle", status_text="Ready")
            threading.Thread(target=_reset, daemon=True).start()
        finally:
            if cancel_registered:
                self._clear_download_cancel(engine_name, cancel_event)
            if swap_held:
                self._end_engine_swap()
            self._switching_to = None
            switch_lock.release()
            self._send_config_snapshot()
            self._send_engines_status()

    def _remove_engine_cache(self, engine_name: str, model: str | None = None):
        """Delete a model's files from disk. Never the one that is in use.

        ``model`` names one model of an engine that offers several (a library
        model, a Qwen3-ASR variant); without it the engine's selected model
        is removed.
        """
        from .engines.status import remove_model_spec

        if engine_name not in ENGINE_REGISTRY:
            self._send_state_error(f"Unknown engine: {engine_name}")
            return
        active = engine_name == self.config.transcription.engine
        name = _engine_display_name(engine_name)
        try:
            spec = engine_model_spec(engine_name, model) if model else None
            if spec is not None:
                current = engine_model_spec(engine_name)
                same_model = current is not None and current.ref == spec.ref and current.subfolder == spec.subfolder
                if active and same_model:
                    self._send_state_error("That model is in use. Switch to another one before removing it.")
                    return
                if spec.ref.is_folder:
                    self._send_state_error("That model is in your own folder. Local Whisper does not delete it.")
                    return
                name = spec.label
                removed = remove_model_spec(spec)
            else:
                if active:
                    self._send_state_error("Switch to another model before removing the one in use.")
                    return
                removed = remove_engine_cache(engine_name)
        except ValueError as exc:
            self._send_state_error(str(exc))
            self._send_engines_status()
            return
        except Exception as exc:
            self._send_state_error(str(exc))
            self._send_engines_status()
            return
        if removed:
            log(
                f"Released {name} language reservation"
                if engine_name == "apple_speech"
                else f"Removed {name} model files",
                "OK",
            )
            msg = (
                f"{name} language reservation released"
                if engine_name == "apple_speech"
                else f"{name} removed"
            )
        else:
            msg = f"{name} was not on this Mac"
        # Don't clobber an active recording/processing state with "idle".
        if not self._busy and not self.recorder.recording:
            self._current_status = msg
            self._send_state_update("idle", status_text=msg)
        self._send_engines_status()

    def _switch_backend(self, backend_id: str):
        """Switch grammar backend in-process. Runs in background thread."""
        # A dictation in progress keeps the grammar instance it already took
        # under the lock, so the swap is safe; waiting a moment just avoids
        # changing the backend under a text that is being polished.
        deadline = time.monotonic() + 20.0
        while self._busy and time.monotonic() < deadline:
            time.sleep(0.2)
        from .config import update_config_backend

        info = BACKEND_REGISTRY.get(backend_id)
        display_name = info.name if info else ("Disabled" if backend_id == "none" else backend_id)

        self._current_status = f"Switching to {display_name}..."
        self._send_state_update()

        # Capture the running backend for rollback. Read it from the live
        # instance: by the time this runs, the caller may already have written
        # the new choice to the config.
        with self._grammar_lock:
            old_grammar = self.grammar
            old_grammar_ready = self._grammar_ready
        previous_backend_id = getattr(old_grammar, "backend_id", None)

        # Disabled case -- no need to try a new backend
        if backend_id == "none":
            with self._grammar_lock:
                self.grammar = None
                self._grammar_ready = False
            if old_grammar is not None:
                try:
                    old_grammar.close()
                except Exception as e:
                    log(f"Error closing grammar: {e}", "WARN")
            update_config_backend(backend_id)
            self.config = get_config()
            self._rebind_shortcuts()
            log("Grammar correction disabled")
            self._current_status = "Ready"
            self._send_state_update()
            self._send_config_snapshot()
            return

        # Update in-memory config so Grammar() initializes the right backend
        self.config.grammar.backend = backend_id
        self.config.grammar.enabled = True

        ok = False
        new_grammar = None
        try:
            new_grammar = Grammar()
            ok = new_grammar.start()
        except Exception as e:
            log(f"Failed to start {display_name}: {e}", "ERR")
            ok = False

        # Three outcomes:
        #   started                -> use it
        #   failed, another backend was working -> go back to that one
        #   failed, nothing was working -> keep the choice and keep trying:
        #     turning grammar on before Ollama or LM Studio is running is
        #     normal, and it should start working the moment the app does.
        can_roll_back = (
            old_grammar is not None
            and old_grammar_ready
            and previous_backend_id not in (None, backend_id)
        )
        waiting = not ok and not can_roll_back and new_grammar is not None

        with self._grammar_lock:
            if ok or waiting:
                if old_grammar is not None and old_grammar is not new_grammar:
                    try:
                        old_grammar.close()
                    except Exception as e:
                        log(f"Error closing old grammar: {e}", "WARN")
                update_config_backend(backend_id)
                self.grammar = new_grammar
                self._grammar_ready = ok
                # 0 makes the next dictation probe the backend straight away.
                self._grammar_last_check = time.monotonic() if ok else 0.0
            elif can_roll_back:
                update_config_backend(previous_backend_id)
                self.grammar = old_grammar
                self._grammar_ready = old_grammar_ready
            else:
                # The backend could not even be created (unknown id).
                update_config_backend(previous_backend_id or "none")
                self.grammar = old_grammar
                self._grammar_ready = old_grammar_ready

        self.config = get_config()
        # Bind (or unbind) transform shortcuts against the now-active backend.
        # This is what makes enabling grammar at runtime light up the
        # proofread/rewrite shortcuts without a service restart.
        self._rebind_shortcuts()

        if ok:
            log(f"Switched to {display_name}")
            self._current_status = "Ready"
            self._send_state_update()
            self._send_config_snapshot()
            return

        if waiting:
            log(f"{display_name} is not reachable yet. Grammar stays on and connects when it is.", "WARN")
            message = f"{display_name} is not running yet. Grammar starts when it is."
        else:
            log(f"{display_name} unavailable", "ERR")
            message = f"{display_name} is not available. Kept the previous setting."
        self._send_state_error(message)
        # Send updated config snapshot so Swift reflects what was kept.
        self._send_config_snapshot()

        def _reset_status():
            time.sleep(4.0)
            if not self._busy and not self.recorder.recording and self._current_status == message:
                self._current_status = "Ready"
                self._send_state_update()
        threading.Thread(target=_reset_status, daemon=True).start()

    def _disable_grammar(self):
        """Disable grammar correction."""
        from .config import update_config_field
        update_config_field("grammar", "enabled", False)
        self.config = get_config()
        with self._grammar_lock:
            self._grammar_ready = False
            if self.grammar:
                try:
                    self.grammar.close()
                except Exception:
                    pass
                self.grammar = None
        # Transform shortcuts have no backend to run against — unbind them so
        # the key combos stop being swallowed system-wide.
        self._rebind_shortcuts()
        log("Grammar correction disabled")
        self._send_config_snapshot()

    # ------------------------------------------------------------------
    # TTS lifecycle (mirrors grammar: flipping tts.enabled must also
    # start/stop the processor and (un)bind the ⌥T shortcut, not just write
    # the config file).
    # ------------------------------------------------------------------

    def _enable_tts(self):
        """Spin up the TTS processor and register its shortcut."""
        if self._tts_processor is not None:
            return
        if self._key_interceptor is None:
            log("Cannot enable TTS: key interceptor not available", "WARN")
            return
        try:
            processor = TTSProcessor(status_callback=self._tts_status_callback)
        except Exception as e:
            log(f"TTS processor failed to initialize: {e}", "ERR")
            self._send_state_error("TTS failed to start")
            return
        self._tts_processor = processor
        self._key_interceptor.set_speaking_handler(processor.stop)
        self._rebind_shortcuts()
        log(f"TTS enabled ({self.config.tts.speak_shortcut})", "OK")
        self._send_config_snapshot()

        # Preload Kokoro eagerly with inline progress reporting so the first
        # ⌥T press is instant and the Voice panel can show a real bar during
        # the ~170 MB download instead of silently blocking the keystroke.
        threading.Thread(
            target=self._preload_tts_model, daemon=True
        ).start()

    def _preload_tts_model(self):
        """Download + load the active voice model now, so Settings shows progress
        and the first speak is instant."""
        from .tts import TTS_TARGETS, active_tts_settings, get_tts_provider_info

        processor = self._tts_processor
        if processor is None:
            return
        lock = self._kokoro_preload_lock
        if not lock.acquire(blocking=False):
            return
        provider_id, model_id, _voice, _speed = active_tts_settings(self.config)
        target = TTS_TARGETS[provider_id]
        name = get_tts_provider_info(provider_id).name
        reporter = ProgressReporter(target, self.ipc.send)
        cancel_event = threading.Event()
        self._register_download_cancel(target, cancel_event)
        try:
            try:
                specs = tts_model_specs(provider_id, model_id)
            except ValueError as exc:
                reporter.finish(error=str(exc))
                return
            for spec in specs:
                if spec.load_path is not None:
                    continue
                reporter.phase("preparing", kind="download")
                try:
                    ensure_model_spec_cached(
                        spec, cancel_event=cancel_event, on_progress=reporter.bytes
                    )
                except DownloadCanceled:
                    reporter.finish(error=f"{name} download canceled.", phase="canceled")
                    return
                except DownloadError as exc:
                    reporter.finish(error=str(exc))
                    return
            provider = processor.get_provider()
            if provider is None:
                reporter.finish(error=f"The {name} voice could not be started.")
                return
            reporter.phase("warming", kind="load")
            # refresh() drops a mismatched model without loading; ensure_loaded
            # forces the real load so the first speak is instant.
            provider.refresh(model_id)
            if not provider.ensure_loaded(model_id):
                reporter.finish(error=getattr(provider, "last_error", "")
                                or f"The {name} voice could not be loaded. See the log for details.")
                return
            reporter.finish()
            log(f"{name} preload complete", "OK")
        except Exception as e:
            log(f"{name} preload failed: {e}", "ERR")
            reporter.finish(error=f"The {name} voice could not be prepared: {e}")
        finally:
            self._clear_download_cancel(target, cancel_event)
            lock.release()

    def _retry_download(self, target_id: str):
        """Run a failed or canceled download again."""
        if target_id in ("kokoro_tts", "phonon_tts", "ming_tts"):
            if self._tts_processor is None:
                self._send_state_error("Turn text-to-speech on first.")
                return
            self._preload_tts_model()
        elif target_id in ENGINE_REGISTRY:
            self._switch_engine(target_id, repair=True)

    def _disable_tts(self):
        """Tear down the TTS processor and unbind its shortcut."""
        if self._tts_processor is None and self._key_interceptor is None:
            return
        processor = self._tts_processor
        self._tts_processor = None
        if self._key_interceptor is not None:
            self._key_interceptor.set_speaking_handler(lambda: None)
            self._key_interceptor.set_speaking_active(False)
            # Rebind without a TTS processor: drops the speak shortcut while
            # keeping any transform shortcuts alive.
            self._rebind_shortcuts()
        if processor is not None:
            try:
                processor.close()
            except Exception as e:
                log(f"Error closing TTS processor: {e}", "WARN")
        log("TTS disabled", "INFO")
        self._send_config_snapshot()
