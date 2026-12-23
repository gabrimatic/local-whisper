# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""App coordinator. Loads the service mixins and owns `service_main`."""

import atexit
import fcntl
import os
import signal
import subprocess
import sys
import threading
import time
import warnings
from pathlib import Path

from pynput import keyboard

from .app_audio_health import AudioHealthMixin
from .app_commands import CommandsMixin
from .app_ipc import IPCMixin
from .app_pipeline import PipelineMixin
from .app_recording import RecordingMixin
from .app_recovery import RecoveryMixin
from .app_switching import SwitchingMixin
from .audio import Recorder
from .audio_processor import AudioProcessor
from .backends import BACKEND_REGISTRY
from .backup import Backup
from .cli.constants import LOCK_FILE
from .cmd_server import CommandServer
from .config import CONFIG_FILE, get_config
from .grammar import Grammar
from .ipc_server import IPCServer
from .key_interceptor import KEYCODE_FOR_KEY_NAME, KeyInterceptor
from .shortcuts import (
    ShortcutProcessor,
    build_shortcut_map,
    normalize_shortcut,
    parse_shortcut,
    validate_shortcut,
)
from .transcriber import Transcriber
from .tts_processor import TTSProcessor
from .ui_bundle import (
    APP_ENV,
    RESTART_CODE,
    app_pids,
    bundled_app,
    install_app,
    installed_app,
    is_current,
    is_service_command,
    open_app,
    quit_app,
    record_runtime,
    remove_old_login_entries,
    reopen_when_quit,
    running_under_app,
)
from .utils import (
    C_BOLD,
    C_CYAN,
    C_DIM,
    C_GREEN,
    C_RESET,
    C_YELLOW,
    check_accessibility_trusted,
    check_microphone_permission,
    log,
    register_notification_sender,
    request_accessibility_permission,
)

warnings.filterwarnings("ignore", message="urllib3 v2 only supports OpenSSL")


KEY_MAP = {
    "alt_r": keyboard.Key.alt_r,
    "alt_l": keyboard.Key.alt_l,
    "ctrl_r": keyboard.Key.ctrl_r,
    "ctrl_l": keyboard.Key.ctrl_l,
    "cmd_r": keyboard.Key.cmd_r,
    "cmd_l": keyboard.Key.cmd_l,
    "shift_r": keyboard.Key.shift_r,
    "shift_l": keyboard.Key.shift_l,
    "caps_lock": keyboard.Key.caps_lock,
    "f1": keyboard.Key.f1,
    "f2": keyboard.Key.f2,
    "f3": keyboard.Key.f3,
    "f4": keyboard.Key.f4,
    "f5": keyboard.Key.f5,
    "f6": keyboard.Key.f6,
    "f7": keyboard.Key.f7,
    "f8": keyboard.Key.f8,
    "f9": keyboard.Key.f9,
    "f10": keyboard.Key.f10,
    "f11": keyboard.Key.f11,
    "f12": keyboard.Key.f12,
}


class App(IPCMixin, RecordingMixin, PipelineMixin, CommandsMixin, SwitchingMixin, AudioHealthMixin, RecoveryMixin):
    """Headless service. No UI. All state changes go over IPC to Swift."""

    def __init__(self):
        self.config = get_config()
        self.backup = Backup()
        self.transcriber = Transcriber()
        try:
            self.grammar = Grammar() if self.config.grammar.enabled else None
        except Exception as e:
            log(f"Grammar backend could not be created: {e}", "ERR")
            self.grammar = None
        self.recorder = Recorder()
        self.audio_processor = AudioProcessor(self.config)

        self._busy = False
        self._settings_operation_active = False
        self._ready = False
        self._grammar_ready = False
        self._grammar_last_check: float = 0.0
        self._grammar_lock = threading.Lock()
        self._state_lock = threading.Lock()
        self._max_timer = None
        self._last_tap_time = 0.0
        self._key_pressed = False
        self._hold_timer: threading.Timer | None = None
        self._hold_recording: bool = False
        self._current_status = "Starting..."
        self._keyboard_listener = None
        self._record_key = KEY_MAP.get(self.config.hotkey.key, keyboard.Key.alt_r)

        self._shortcut_processor: ShortcutProcessor | None = None
        self._shortcut_processor_grammar = None
        self._rebind_lock = threading.Lock()
        self._key_interceptor: KeyInterceptor | None = None
        self._tts_processor: TTSProcessor | None = None

        self._stop_event = threading.Event()
        self._cleaned_up = False

        self._last_model_use: float = time.time()
        self._idle_timer: threading.Timer | None = None
        self._models_loaded: bool = True

        self._monitor_heartbeat_timer: threading.Timer | None = None
        self._listener_watchdog_timer: threading.Timer | None = None
        self._download_cancel_lock = threading.Lock()
        self._download_cancel_events: dict[str, threading.Event] = {}
        # One model change at a time; a second request is refused, not queued.
        self._engine_switch_lock = threading.Lock()
        self._kokoro_preload_lock = threading.Lock()
        # Why the transcription engine is not usable right now ("" when it is).
        self._engine_problem = ""
        # Engine id while a model change is running, for clients that connect mid-switch.
        self._switching_to: str | None = None

        self.ipc = IPCServer()
        self.ipc.set_on_connect(self._on_swift_connect)
        self.ipc.set_message_handler(self._handle_ipc_message)
        self.ipc.start()

        self._cmd_server = CommandServer(self._handle_command)
        self._cmd_server.start()

        register_notification_sender(
            lambda title, body: self.ipc.send({"type": "notification", "title": title, "body": body})
        )

        threading.Thread(target=self._init, daemon=True).start()

    # ------------------------------------------------------------------
    # Initialization
    # ------------------------------------------------------------------

    def _init(self):
        """Initialize services (runs in background thread)."""
        log("Starting...")
        self._current_status = "Starting servers..."
        self._send_state_update()

        # Start the transcription engine. A failure here must not take the
        # service down: without it there is no Settings window to pick another
        # engine in, and launchd does not restart a clean exit. The service
        # stays up, says what is wrong, and tries the engine again on the next
        # dictation.
        self._start_engine_at_boot()
        self._ready = True

        # Check grammar backend if enabled. When the backend isn't up yet
        # (e.g. Ollama starts after Local Whisper), KEEP the Grammar instance:
        # the lazy reconnect in _check_grammar_connection and the running()
        # probe in ShortcutProcessor recover the moment the backend appears,
        # instead of leaving grammar and transform shortcuts dead all session.
        if self.config.grammar.enabled and self.grammar is not None:
            self._current_status = "Initializing grammar..."
            self._send_state_update("processing", status_text="Initializing grammar...")
            try:
                self._grammar_ready = self.grammar.start()
            except Exception as e:
                log(f"Grammar backend failed to start: {e}", "ERR")
                self._grammar_ready = False
            if not self._grammar_ready:
                log(
                    f"{self.grammar.name} not available yet — will keep checking in the background.",
                    "WARN",
                )
        else:
            log("Grammar correction disabled", "INFO")

        # Always start KeyInterceptor for recording-mode key suppression
        self._key_interceptor = KeyInterceptor()
        self._key_interceptor.set_recording_handler(self._on_recording_key)

        # Create the TTS processor if enabled (its shortcut binds in _rebind_shortcuts)
        if self.config.tts.enabled:
            try:
                self._tts_processor = TTSProcessor(status_callback=self._tts_status_callback)
                self._key_interceptor.set_speaking_handler(self._tts_processor.stop)
            except Exception as e:
                log(f"TTS processor failed to initialize: {e}", "ERR")
                self._tts_processor = None

        # Text-to-speech is on but its voice never arrived (a canceled or
        # failed download): fetch it now, with progress, instead of failing
        # on the first press of the speak shortcut.
        if self._tts_processor is not None:
            try:
                from .engines.status import tts_model_specs
                from .tts import active_tts_settings

                provider_id, model_id, _voice, _speed = active_tts_settings(self.config)
                if any(spec.load_path is None for spec in tts_model_specs(provider_id, model_id)):
                    threading.Thread(target=self._preload_tts_model, daemon=True).start()
            except ValueError as exc:
                log(f"Kokoro voice setting is not usable: {exc}", "WARN")

        # Bind transform + TTS shortcuts and the recording-trigger suppression
        self._rebind_shortcuts()

        if self._key_interceptor.start():
            log("Key interceptor started", "OK")
        else:
            log("Key interceptor failed to start", "WARN")

        # Start the hotkey listener immediately after the interceptor: with a
        # non-modifier trigger (e.g. F6) the interceptor suppresses the key
        # and relies on this listener observing the same events, so the gap
        # between the two must stay minimal. A watchdog restarts the listener
        # if it ever dies.
        self._start_keyboard_listener()
        self._schedule_listener_watchdog()

        if self._engine_problem:
            self._send_state_error(self._engine_problem)
        else:
            self._current_status = "Ready"
            self._send_state_update()
        self._send_engines_status()
        key_name = self.config.hotkey.key.upper().replace("_", " ")
        log(f"Double-tap {key_name} to copy, hold to paste", "OK")

        # The app asks for it and starts the engine again once it is granted.
        if not check_accessibility_trusted():
            log("Accessibility is not allowed yet: the trigger key does not work until it is", "WARN")

        # Start idle unload timer
        self._schedule_idle_unload()

        # Start audio monitor heartbeat
        self._schedule_monitor_heartbeat()

        try:
            self._recover_pending_audio()
        except Exception as e:
            log(f"Recovery pass failed to start: {e}", "WARN")

    def _exit_app(self):
        """Exit the application from any thread."""
        threading.Timer(0.5, self._cleanup).start()

    # ------------------------------------------------------------------
    # Shortcut binding (single source of truth)
    # ------------------------------------------------------------------

    def _rebind_shortcuts(self):
        """Rebuild every CGEventTap binding from the current config.

        Called at startup and whenever shortcuts/tts/hotkey/grammar state
        changes, so edits in Settings take effect immediately — no restart.
        """
        interceptor = self._key_interceptor
        if interceptor is None:
            return
        with self._rebind_lock:
            interceptor.clear_shortcuts()
            config = self.config

            with self._grammar_lock:
                grammar = self.grammar

            # A non-modifier recording trigger (e.g. F6) is suppressed by
            # keycode alone, BEFORE binding lookup — any shortcut sharing
            # that key could never fire. Reject such bindings loudly instead
            # of registering dead keys.
            record_key_name = (
                config.hotkey.key if config.hotkey.key in KEYCODE_FOR_KEY_NAME else None
            )

            # Text-transform shortcuts need a grammar backend instance; it
            # does NOT have to be reachable right now — the processor probes
            # running() per trigger and shows "Backend unavailable", so a
            # backend that comes up later starts working without a rebind.
            bindings: dict = {}
            bound_transforms: list[str] = []
            if config.shortcuts.enabled and grammar is not None:
                if self._shortcut_processor is None or self._shortcut_processor_grammar is not grammar:
                    self._shortcut_processor = ShortcutProcessor(
                        grammar, status_callback=self._shortcut_status_callback
                    )
                    self._shortcut_processor_grammar = grammar
                bindings, problems = build_shortcut_map(config)
                for problem in problems:
                    log(f"Shortcut config: {problem}", "WARN")
                for combo in [c for c in bindings if c[0] == record_key_name]:
                    log(
                        f"{bindings[combo]} shortcut uses the recording trigger "
                        f"key '{record_key_name}' — binding skipped",
                        "WARN",
                    )
                    del bindings[combo]
                for (key, modifiers), mode_id in bindings.items():
                    interceptor.register_shortcut(
                        set(modifiers), key,
                        lambda mid=mode_id: self._shortcut_processor.trigger(mid)
                    )
                    bound_transforms.append(
                        f"{normalize_shortcut('+'.join(sorted(modifiers) + [key]))} ({mode_id})"
                    )

            # TTS speak shortcut is independent of grammar.
            if config.tts.enabled and self._tts_processor is not None:
                shortcut = config.tts.speak_shortcut
                error = validate_shortcut(shortcut)
                if error:
                    log(f"TTS shortcut '{shortcut}': {error}", "WARN")
                elif shortcut and shortcut.strip():
                    modifiers, key = parse_shortcut(shortcut)
                    if key == record_key_name:
                        log(
                            f"TTS shortcut '{shortcut}' uses the recording trigger "
                            f"key '{record_key_name}' — TTS shortcut disabled",
                            "WARN",
                        )
                    elif (key, frozenset(modifiers)) in bindings:
                        log(
                            f"TTS shortcut '{shortcut}' conflicts with "
                            f"{bindings[(key, frozenset(modifiers))]} — TTS shortcut disabled",
                            "WARN",
                        )
                    else:
                        interceptor.register_shortcut(modifiers, key, self._tts_processor.trigger)
                        log(f"TTS: {normalize_shortcut(shortcut)} to speak selected text", "OK")

            if bound_transforms:
                log("Shortcuts: " + "  ".join(bound_transforms), "OK")

            # Suppress a non-modifier recording trigger (e.g. F6) so pressing
            # it never leaks a keystroke into the frontmost app. Modifier
            # triggers map to None here and are unaffected.
            interceptor.set_record_keycode(KEYCODE_FOR_KEY_NAME.get(config.hotkey.key))

            # Interception pauses while recording/processing. Capture mode is
            # separate: while the Settings shortcut recorder is armed, bound
            # combos must PASS THROUGH (not be swallowed) so they reach the
            # recorder and it can show its conflict notice.
            interceptor.set_enabled_guard(
                lambda: (not self.recorder.recording
                         and not self._busy
                         and not (self._shortcut_processor and self._shortcut_processor.is_busy()))
            )
            interceptor.set_capture_guard(
                lambda: getattr(self, "_shortcut_capture_paused", False)
            )

    def _set_record_key(self, key_name: str) -> bool:
        """Point the hotkey listener at a new trigger key. Returns False if unknown."""
        new_key = KEY_MAP.get(key_name)
        if new_key is None:
            log(f"Unknown hotkey '{key_name}' — keeping current trigger", "WARN")
            return False
        changed = new_key != self._record_key
        self._record_key = new_key
        self._rebind_shortcuts()
        if changed:
            log(f"Recording trigger is now {key_name.upper().replace('_', ' ')}", "OK")
        return True

    # ------------------------------------------------------------------
    # Idle model management
    # ------------------------------------------------------------------

    def _touch_model_activity(self):
        """Mark models as recently used. Reloads if needed, resets idle timer."""
        self._last_model_use = time.time()
        if not self._models_loaded:
            if not self._reload_models():
                return False
        self._schedule_idle_unload()
        return True

    def _schedule_idle_unload(self):
        """(Re)schedule the idle unload timer."""
        if self._idle_timer:
            self._idle_timer.cancel()
        minutes = self.config.service.idle_unload_minutes
        if minutes <= 0:
            return
        self._idle_timer = threading.Timer(minutes * 60, self._idle_unload)
        self._idle_timer.daemon = True
        self._idle_timer.start()

    def _idle_unload(self):
        """Unload models after idle timeout.

        Must hold ``_state_lock`` around the busy check AND the unload so a
        concurrent ``_touch_model_activity`` → ``transcribe()`` path can't
        observe ``_busy=False``, start a transcription, and then have the
        engine nulled out from under it.
        """
        with self._state_lock:
            if self._busy or self.recorder.recording:
                self._schedule_idle_unload()
                return
            log(f"Idle for {int((time.time() - self._last_model_use) / 60)}min — unloading models", "INFO")
            self.transcriber.unload()
            if self._tts_processor:
                self._tts_processor.unload_model()
            self._models_loaded = False

    def _start_engine_at_boot(self):
        """Load the configured engine, downloading its model first if needed."""
        from .engines.download_progress import ProgressReporter
        from .engines.status import engine_model_spec

        engine_id = self.transcriber.engine_id
        name = self.transcriber.name
        reporter = None
        cancel_event = threading.Event()
        needs_download = False
        try:
            spec = engine_model_spec(engine_id)
            needs_download = spec is not None and spec.load_path is None and not spec.ref.is_folder
            if spec is not None:
                name = spec.label
        except ValueError:
            spec = None

        if needs_download:
            reporter = ProgressReporter(engine_id, self.ipc.send)
            reporter.phase("preparing", kind="download")
            self._register_download_cancel(engine_id, cancel_event)
            self._current_status = f"Downloading {name}..."
            self._send_state_update("idle", status_text=self._current_status)
        else:
            self._current_status = f"Loading {name}..."
            self._send_state_update("processing", status_text=self._current_status)

        try:
            ok = self.transcriber.start(
                cancel_event=cancel_event,
                on_progress=reporter.bytes if reporter is not None else None,
            )
        except Exception as exc:
            log(f"{name} raised while starting: {exc}", "ERR")
            ok = False
            self.transcriber.last_error = str(exc)
        finally:
            if needs_download:
                self._clear_download_cancel(engine_id, cancel_event)

        if ok:
            self._engine_problem = ""
            self._models_loaded = True
            self._engines_that_failed_to_load().discard(engine_id)
            if reporter is not None:
                reporter.finish()
            return

        if self.transcriber.canceled:
            problem = f"{name} is not downloaded. Open Settings to download it or pick another model."
        else:
            problem = self.transcriber.last_error or f"{name} could not be started."
        self._engine_problem = problem
        # The next dictation retries the load instead of assuming a model.
        self._models_loaded = False
        if reporter is not None:
            reporter.finish(
                error=problem,
                phase="canceled" if self.transcriber.canceled else None,
            )
        log(f"Transcription is not available yet: {problem}", "ERR")

    def _reload_models(self):
        """Load the engine again after an idle unload or a failed start."""
        log("Reloading models...", "INFO")
        self._send_state_update("processing", status_text="Reloading models...")
        if not self.transcriber.ensure_loaded():
            problem = self.transcriber.last_error or "The transcription model could not be loaded."
            self._engine_problem = problem
            log(f"Failed to reload transcription engine: {problem}", "ERR")
            self._send_state_error(problem)
            return False
        self._engine_problem = ""
        self._models_loaded = True
        self._engines_that_failed_to_load().discard(self.config.transcription.engine)
        self._send_state_update()
        log("Models reloaded", "OK")
        return True

    def run(self):
        """Block until stop."""
        self._stop_event.wait()

    # ------------------------------------------------------------------
    # Shortcut / TTS status callbacks
    # ------------------------------------------------------------------

    def _shortcut_status_callback(self, phase: str, status_text: str):
        """Forward shortcut processor status to Swift via IPC."""
        self.ipc.send({
            "type": "state_update",
            "phase": phase,
            "duration_seconds": 0.0,
            "rms_level": 0.0,
            "text": None,
            "status_text": status_text,
        })

    def _tts_status_callback(self, phase: str, status_text: str):
        """Forward TTS processor status to Swift via IPC. Also manages Esc interception."""
        if self._key_interceptor:
            # Only swallow Esc system-wide while audio is actually playing.
            # During the (potentially long) processing phase the user's Esc
            # keystrokes belong to their frontmost app.
            self._key_interceptor.set_speaking_active(phase == "speaking")
        self.ipc.send({
            "type": "state_update",
            "phase": phase,
            "duration_seconds": 0.0,
            "rms_level": 0.0,
            "text": None,
            "status_text": status_text,
        })

    # ------------------------------------------------------------------
    # Update
    # ------------------------------------------------------------------

    def _update_service(self):
        """Pull latest changes, update dependencies, rebuild Swift targets, and restart."""
        log("Update requested from Swift UI.")

        if self.recorder.recording or self._busy:
            self._send_state_update("error", status_text="Finish current recording before updating")
            return

        def report(phase: str, status_text: str):
            self._send_state_update(phase, status_text=status_text)

        try:
            from .cli.doctor import cmd_update
            ok = cmd_update(
                status_callback=report,
                restart_callback=self._restart_service,
                wait_after_restart=False,
            )
            if ok:
                self._send_state_done("", status="Update complete")
        except Exception as e:
            log(f"Update failed: {e}", "ERR")
            self._send_state_update("error", status_text="Update failed")

    # ------------------------------------------------------------------
    # Restart
    # ------------------------------------------------------------------

    def _restart_service(self):
        """Start this service again with fresh code and models."""
        log("Restart requested.")
        self._cleanup()
        sys.stdout.flush()
        sys.stderr.flush()
        if running_under_app():
            # The app starts the engine again when it sees this code.
            os._exit(RESTART_CODE)
        os.execv(sys.executable, [sys.executable] + sys.argv)

    # ------------------------------------------------------------------
    # Quit / cleanup
    # ------------------------------------------------------------------

    def _quit(self, _):
        """Quit the application with cleanup."""
        self._cleanup()

    def _cleanup(self):
        """Clean up all resources before exit."""
        with self._state_lock:
            if self._cleaned_up:
                return
            self._cleaned_up = True
        log("Shutting down...", "INFO")

        # Stop monitor stream before anything else
        self.recorder.stop_monitoring()

        # Cancel any running timer
        if self._max_timer:
            self._max_timer.cancel()
            self._max_timer = None

        if self._idle_timer:
            self._idle_timer.cancel()
            self._idle_timer = None

        if self._monitor_heartbeat_timer:
            self._monitor_heartbeat_timer.cancel()
            self._monitor_heartbeat_timer = None

        if self._listener_watchdog_timer:
            self._listener_watchdog_timer.cancel()
            self._listener_watchdog_timer = None

        # Stop recording if active
        if self.recorder.recording:
            log("Stopping active recording...", "INFO")
            self.recorder.stop()

        # Stop keyboard listener
        if self._keyboard_listener:
            try:
                self._keyboard_listener.stop()
                log("Keyboard listener stopped", "OK")
            except Exception:
                pass

        # Stop TTS processor
        if self._tts_processor:
            try:
                self._tts_processor.close()
                log("TTS processor stopped", "OK")
            except Exception:
                pass

        # Stop key interceptor
        if self._key_interceptor:
            try:
                self._key_interceptor.stop()
                log("Key interceptor stopped", "OK")
            except Exception:
                pass

        # Clean up grammar resources
        with self._grammar_lock:
            grammar = self.grammar
            self.grammar = None
        if grammar is not None:
            try:
                grammar.close()
            except Exception as e:
                log(f"Error closing grammar: {e}", "WARN")

        # Shut down transcription engine
        try:
            self.transcriber.close()
        except Exception as e:
            log(f"Error closing transcription engine: {e}", "ERR")

        # Stop command server
        try:
            self._cmd_server.stop()
        except Exception:
            pass

        # Stop IPC server
        try:
            self.ipc.stop()
        except Exception:
            pass

        log("Goodbye!", "OK")

        # Unblock run()
        self._stop_event.set()


# ---------------------------------------------------------------------------
# Service logging
# ---------------------------------------------------------------------------

LOG_FILE = Path.home() / ".whisper" / "service.log"
LOG_MAX_SIZE = 1_000_000  # ~1MB


def _setup_service_logging():
    """Redirect stdout/stderr to service log when not attached to a terminal."""
    if sys.stdout.isatty():
        return
    LOG_FILE.parent.mkdir(parents=True, exist_ok=True)
    if LOG_FILE.exists() and LOG_FILE.stat().st_size > LOG_MAX_SIZE:
        LOG_FILE.write_text("")
    log_fd = open(LOG_FILE, "a", buffering=1, encoding="utf-8")
    sys.stdout = log_fd
    sys.stderr = log_fd


def _acquire_service_lock(lock_path: str = LOCK_FILE):
    """Acquire the cross-install service lock, or return None if another service owns it."""
    path = Path(lock_path)
    path.parent.mkdir(parents=True, exist_ok=True)
    lock_fd = os.open(str(path), os.O_CREAT | os.O_WRONLY, 0o600)
    lock_file = os.fdopen(lock_fd, "w")
    try:
        fcntl.flock(lock_file, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        lock_file.close()
        return None
    return lock_file


def _release_service_lock(lock_file):
    try:
        fcntl.flock(lock_file, fcntl.LOCK_UN)
    finally:
        lock_file.close()


def _service_process_pids() -> list[int]:
    """Return same-user Local Whisper service PIDs, excluding this process."""
    current_pid = os.getpid()
    uid = os.getuid()
    try:
        result = subprocess.run(
            ["ps", "-axo", "pid=,uid=,command="],
            capture_output=True,
            text=True,
            timeout=3,
        )
    except Exception:
        return []
    if result.returncode != 0:
        return []

    pids: list[int] = []
    for line in result.stdout.splitlines():
        parts = line.strip().split(None, 2)
        if len(parts) != 3:
            continue
        try:
            pid = int(parts[0])
            process_uid = int(parts[1])
        except ValueError:
            continue
        command = parts[2]
        if pid == current_pid or process_uid != uid:
            continue
        if is_service_command(command):
            pids.append(pid)
    return pids


def _terminate_duplicate_services():
    """Stop legacy duplicate services that used a HOME-scoped lock path."""
    pids = _service_process_pids()
    if not pids:
        return
    log(f"Stopping duplicate Local Whisper services: {', '.join(map(str, pids))}", "WARN")
    for pid in pids:
        try:
            os.kill(pid, signal.SIGTERM)
        except ProcessLookupError:
            continue
        except PermissionError:
            log(f"Permission denied stopping duplicate service pid {pid}", "WARN")
    deadline = time.time() + 3.0
    remaining = set(pids)
    while remaining and time.time() < deadline:
        for pid in list(remaining):
            try:
                os.kill(pid, 0)
            except ProcessLookupError:
                remaining.remove(pid)
        time.sleep(0.1)
    for pid in remaining:
        try:
            os.kill(pid, signal.SIGKILL)
            log(f"Force-killed duplicate Local Whisper service pid {pid}", "WARN")
        except ProcessLookupError:
            pass
        except PermissionError:
            log(f"Permission denied force-killing duplicate service pid {pid}", "WARN")


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

def _hand_over_to_app() -> bool:
    """Started without the app, by a login entry of an earlier version.

    macOS would list this process as Python and tie the permissions to that
    one Python version. Open the app instead; it runs the engine itself.
    False when this install has no app.
    """
    app = install_app()
    if app is None:
        return False
    if app_pids(include_old=False):
        # The app is up already; only the old entry was left.
        remove_old_login_entries()
        return True
    log("Opening Local Whisper, which runs the engine from now on")
    record_runtime()
    _terminate_duplicate_services()
    quit_app()
    open_app(app)
    return True


def _update_running_app() -> bool:
    """After an update the app in Applications is still the previous one.

    Replaces it and lets the new one take over. True when this engine has
    to make way for that.
    """
    running = Path(os.environ[APP_ENV]).resolve()
    bundled = bundled_app()
    if not bundled.exists():
        return False
    if running != bundled.resolve() and (running != installed_app().resolve() or is_current(running, bundled)):
        return False
    app = install_app()
    if app is None or not is_current(app, bundled):
        return False
    log("Updating Local Whisper in Applications")
    record_runtime()
    reopen_when_quit(app, os.getppid())
    return True


def _leave_with_app():
    """Do not outlive the app: open it again if it crashed, then stop."""
    app_pid = os.getppid()

    def watch():
        while os.getppid() == app_pid:
            time.sleep(2)
        log("The app is gone", "WARN")
        if not app_pids():
            open_app(Path(os.environ[APP_ENV]))
        os.kill(os.getpid(), signal.SIGTERM)

    threading.Thread(target=watch, daemon=True).start()


def service_main():
    """Entry point for the engine, started by the app."""
    _setup_service_logging()
    from_app = running_under_app()
    if from_app:
        try:
            if _update_running_app():
                return
        except Exception as e:
            log(f"The app could not be updated: {e}", "WARN")
    elif not os.environ.get("LOCAL_WHISPER_HEADLESS") and _hand_over_to_app():
        return
    log(
        "Runtime identity: "
        f"executable={sys.executable} "
        f"realpath={os.path.realpath(sys.executable)} "
        f"prefix={sys.prefix}",
        "INFO",
    )

    # Older installs shipped a LaunchAgent plist that hard-pinned
    # HF_HUB_OFFLINE=1, which blocked on-demand downloads when users switched
    # engines or enabled TTS mid-session. Clear it in-process so those installs
    # get the fix on next restart without needing to re-run setup.sh.
    os.environ.pop("HF_HUB_OFFLINE", None)

    # Single-instance lock shared by source, pip, and Homebrew installs.
    lock_file = _acquire_service_lock()
    if lock_file is None and from_app:
        # A service of an earlier version is still up. The app's own engine
        # is the one that holds the permissions, so it takes over.
        _terminate_duplicate_services()
        lock_file = _acquire_service_lock()
    if lock_file is None:
        print("Local Whisper is already running.", file=sys.stderr)
        sys.exit(0)
    atexit.register(_release_service_lock, lock_file)
    _terminate_duplicate_services()

    config = get_config()

    if from_app:
        for label in remove_old_login_entries():
            log(f"Removed the old login entry {label}")
        _leave_with_app()
    else:
        # Without the app this process asks for itself.
        if not check_accessibility_trusted():
            request_accessibility_permission()
        mic_ok, mic_msg = check_microphone_permission()
        if not mic_ok:
            log(f"Microphone permission is missing: {mic_msg}", "ERR")

    key_name = config.hotkey.key.upper().replace("_", " ")

    if config.grammar.enabled and config.grammar.backend and config.grammar.backend != "none":
        backend_id = config.grammar.backend
        backend_info = BACKEND_REGISTRY.get(backend_id)
        grammar_info = backend_info.name if backend_info else backend_id
    else:
        config.grammar.enabled = False
        grammar_info = "Disabled"

    print()
    print(f"  {C_BOLD}╭────────────────────────────────────────╮{C_RESET}")
    print(f"  {C_BOLD}│{C_RESET}  {C_CYAN}Whisper{C_RESET} · Voice -> Text + Grammar    {C_BOLD}│{C_RESET}")
    if config.transcription.engine == "remote":
        print(f"  {C_BOLD}│{C_RESET}  {C_YELLOW}Remote server{C_RESET} · audio is uploaded    {C_BOLD}│{C_RESET}")
    else:
        print(f"  {C_BOLD}│{C_RESET}  {C_GREEN}On this Mac{C_RESET} · No Cloud · Private     {C_BOLD}│{C_RESET}")
    print(f"  {C_BOLD}├────────────────────────────────────────┤{C_RESET}")
    print(f"  {C_BOLD}│{C_RESET}  Double-tap {C_YELLOW}{key_name}{C_RESET} to copy        {C_BOLD}│{C_RESET}")
    print(f"  {C_BOLD}│{C_RESET}  Hold {C_YELLOW}{key_name}{C_RESET}, release -> paste      {C_BOLD}│{C_RESET}")
    print(f"  {C_BOLD}╰────────────────────────────────────────╯{C_RESET}")
    print()
    print(f"  {C_DIM}Engine:{C_RESET}  {config.transcription.engine}")
    print(f"  {C_DIM}Grammar:{C_RESET} {grammar_info}")
    print(f"  {C_DIM}Config:{C_RESET}  {CONFIG_FILE}")
    print(f"  {C_DIM}Backup:{C_RESET}  {config.backup.path}")
    print()

    app = App()

    def handle_signal(*_):
        app._stop_event.set()

    signal.signal(signal.SIGINT, handle_signal)
    signal.signal(signal.SIGTERM, handle_signal)

    app.run()
    app._cleanup()


if __name__ == "__main__":
    service_main()
