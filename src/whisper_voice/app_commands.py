# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Commands mixin: CLI command socket handlers (whisper, listen, transcribe)."""

import base64
import io
import shutil
import subprocess
import threading
import wave
from pathlib import Path

import numpy as np

from .app_pipeline import NO_SPEECH
from .long_session import gap_marker
from .utils import check_accessibility_trusted, microphone_permission_state

# Command options this service supports (answered by the "capabilities" action).
SERVICE_FEATURES = ("whisper_output", "whisper_speed")

# Raw WAV bytes per "audio" frame on the command socket (base64 makes each
# JSON line about 350 KB).
_AUDIO_FRAME_BYTES = 256 * 1024


def _wav_bytes(audio: np.ndarray, sample_rate: int) -> bytes:
    """Encode mono float32 samples as a 16-bit PCM WAV file."""
    pcm = (np.clip(np.asarray(audio, dtype=np.float32), -1.0, 1.0) * 32767.0).astype("<i2")
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wav:
        wav.setnchannels(1)
        wav.setsampwidth(2)
        wav.setframerate(int(sample_rate))
        wav.writeframes(pcm.tobytes())
    return buf.getvalue()


class CommandsMixin:
    """Handles commands arriving over the command socket (lw whisper/listen/transcribe)."""

    # ------------------------------------------------------------------
    # Command socket handler
    # ------------------------------------------------------------------

    def _handle_command(self, request: dict, send: callable):
        """Handle a CLI command from the command socket.

        Requests use the ``action`` key (same vocabulary as responses).
        """
        action = request.get("action")
        stop_event = request.get("_stop_event", threading.Event())

        if action == "whisper":
            self._cmd_whisper(request, send, stop_event)
        elif action == "listen":
            self._cmd_listen(request, send, stop_event)
        elif action == "transcribe":
            self._cmd_transcribe(request, send, stop_event)
        elif action == "status":
            self._cmd_status(send)
        elif action == "capabilities":
            # Options this service understands, so a newer CLI can refuse
            # instead of having them ignored by an older service.
            send({"type": "done", "success": True, "features": list(SERVICE_FEATURES)})
        elif action == "reload_config":
            self._cmd_reload_config(send)
        elif action == "stop":
            # Stop is handled by the disconnect watcher in cmd_server
            pass
        else:
            send({"type": "error", "message": f"Unknown command: {action}"})

    def _cmd_reload_config(self, send: callable):
        """Re-read config.toml after an external writer changed it.

        Everything live-reloadable applies immediately (hotkey, shortcuts,
        TTS binding, replacements, dictation commands). Engine and grammar
        backend changes go through their normal switch paths in the
        background — the same code the Settings UI uses.
        """
        import threading as _threading
        import time

        from .config import reload_config
        from .utils import log

        old = self.config
        old_engine = old.transcription.engine
        old_backend = old.grammar.backend if old.grammar.enabled else "none"
        old_tts_enabled = old.tts.enabled

        def _engine_runtime_config(config, engine_id):
            if engine_id == "parakeet_v3":
                return config.parakeet.model
            if engine_id == "qwen3_asr":
                return config.qwen3_asr.model
            if engine_id == "whisperkit":
                return config.whisper.model
            if engine_id == "apple_speech":
                return config.apple_speech.locale
            return None

        old_engine_runtime = _engine_runtime_config(old, old_engine)

        try:
            self.config = reload_config()
        except Exception as e:
            send({"type": "error", "message": f"Reload failed: {e}"})
            return

        new = self.config
        self._set_record_key(new.hotkey.key)  # also rebinds shortcuts
        self._schedule_idle_unload()

        new_backend = new.grammar.backend if new.grammar.enabled else "none"
        backend_changed = new_backend != old_backend
        tts_changed = new.tts.enabled != old_tts_enabled
        engine_changed = new.transcription.engine != old_engine
        active_engine_config_changed = (
            not engine_changed
            and _engine_runtime_config(new, new.transcription.engine) != old_engine_runtime
        )
        engine_needs_switch = engine_changed or active_engine_config_changed

        def _apply_switches():
            # Sequential, and waits out a busy pipeline first: the switch
            # helpers silently refuse while _busy, which would leave the
            # config claiming an engine/backend that never actually loaded.
            deadline = time.time() + 120.0
            while (self._busy or self.recorder.recording) and time.time() < deadline:
                time.sleep(0.5)
            if self._busy or self.recorder.recording:
                log("Reload: service stayed busy — engine/backend switch skipped", "ERR")
                self._send_state_error("Reload switch skipped (busy) — restart to apply")
                return
            if backend_changed:
                if new_backend == "none":
                    self._disable_grammar()
                else:
                    self._switch_backend(new_backend)
            if tts_changed:
                (self._enable_tts if new.tts.enabled else self._disable_tts)()
            if engine_needs_switch:
                self._switch_engine(new.transcription.engine)

        if backend_changed or tts_changed or engine_needs_switch:
            _threading.Thread(target=_apply_switches, daemon=True).start()

        self._send_config_snapshot()
        send({
            "type": "done",
            "success": True,
            "engine_switching": engine_needs_switch,
        })

    def _cmd_status(self, send: callable):
        """Return a lightweight readiness snapshot for update/restart verification."""
        model_running = bool(self.transcriber.running())
        send({
            "type": "done",
            "success": True,
            "ready": bool(self._ready),
            "models_loaded": bool(getattr(self, "_models_loaded", model_running) and model_running),
            "busy": bool(self._busy),
            "recording": bool(self.recorder.recording),
            "engine": self.config.transcription.engine,
            # Set while the engine cannot transcribe (model missing, load
            # failed, server unreachable).
            "problem": getattr(self, "_engine_problem", "") or None,
            # As the engine sees them. A check in the terminal would answer
            # for the terminal app instead.
            "microphone": microphone_permission_state(),
            "accessibility": check_accessibility_trusted(),
        })

    def _cmd_whisper(self, request: dict, send: callable, stop_event: threading.Event):
        """Speak text aloud via TTS, or send it back as a WAV file.

        Request keys: ``text``; optional ``voice``, ``speed`` (TTS_SPEED_MIN
        to TTS_SPEED_MAX, default [kokoro_tts] speed) and ``output``. With
        ``output="wav"`` nothing plays: the service answers with ``audio``
        frames (base64 pieces of one WAV file, mono 16-bit PCM at 24 kHz)
        followed by ``done``.
        """
        from .config import parse_tts_speed

        if self._touch_model_activity() is False:
            send({"type": "error", "message": self._reload_failure_message()})
            return
        text = request.get("text", "")
        if not isinstance(text, str) or not text.strip():
            send({"type": "error", "message": "No text provided"})
            return
        text = text.strip()
        # Kokoro turns text like "..." into a short breath; refuse instead.
        if not any(ch.isalnum() for ch in text):
            send({"type": "error", "message": "The text has no words to speak."})
            return

        output = request.get("output") or None
        if output not in (None, "wav"):
            send({"type": "error", "message": f"Unknown output format {output!r}. The only format is \"wav\"."})
            return
        from .tts import active_tts_settings

        provider_id, model_id, default_voice, default_speed = active_tts_settings(self.config)
        voice = request.get("voice") or default_voice
        if not isinstance(voice, str):
            send({"type": "error", "message": f"The voice must be a voice name, for example {default_voice}."})
            return
        voice = voice.strip()
        speed = request.get("speed")
        try:
            speed = parse_tts_speed(default_speed if speed is None else speed)
        except ValueError as e:
            send({"type": "error", "message": str(e)})
            return

        if not self.config.tts.enabled:
            send({
                "type": "error",
                "message": "Text-to-speech is off. Turn it on in Settings > Voice, or with: lw config",
            })
            return

        send({"type": "started", "action": "whisper"})

        own_provider = None
        try:
            # Get or create TTS provider (reuse from TTS processor if available)
            if self._tts_processor:
                provider = self._tts_processor.get_provider()
            else:
                from .tts import create_tts_provider
                provider = own_provider = create_tts_provider(self.config.tts.provider)
                provider.start()

            if provider is None:
                send({"type": "error", "message": "The text-to-speech provider could not start. See: lw log"})
                return

            provider.refresh(model_id)
            if not provider.ensure_loaded(model_id):
                send({
                    "type": "error",
                    "message": getattr(provider, "last_error", "")
                    or f"The text-to-speech voice is not ready. Download it with: lw models download {provider_id}",
                })
                return

            if output == "wav":
                rendered = provider.render(text, stop_event, speaker=voice, speed=speed)
                if rendered is None or stop_event.is_set():
                    send({"type": "error", "message": "Stopped before the audio was complete."})
                    return
                audio, sample_rate = rendered
                wav = _wav_bytes(audio, sample_rate)
                for i in range(0, len(wav), _AUDIO_FRAME_BYTES):
                    send({"type": "audio", "data": base64.b64encode(wav[i:i + _AUDIO_FRAME_BYTES]).decode("ascii")})
                send({
                    "type": "done",
                    "success": True,
                    "format": "wav",
                    "sample_rate": sample_rate,
                    "channels": 1,
                    "sample_width": 2,
                    "duration": round(len(audio) / sample_rate, 3),
                    "bytes": len(wav),
                })
                return

            provider.speak(text, stop_event, speaker=voice, speed=speed)
            if stop_event.is_set():
                send({"type": "error", "message": "Stopped before the speech finished."})
                return
            send({"type": "done", "success": True})
        except Exception as e:
            send({"type": "error", "message": str(e) or type(e).__name__})
        finally:
            # A provider made just for this request holds a loaded model.
            if own_provider is not None:
                try:
                    own_provider.close()
                except Exception:
                    pass

    def _reload_failure_message(self) -> str:
        """Why the speech model could not be loaded, for the CLI."""
        return getattr(self, "_engine_problem", "") or "Model reload failed"

    def _cmd_listen(self, request: dict, send: callable, stop_event: threading.Event):
        """Record from microphone, transcribe, and return text."""
        if self._touch_model_activity() is False:
            send({"type": "error", "message": self._reload_failure_message()})
            return
        with self._state_lock:
            if self._busy or self.recorder.recording:
                send({"type": "error", "message": "Service is busy"})
                return
            if not self._ready:
                send({"type": "error", "message": "Service not ready"})
                return
            self._busy = True

        max_duration = request.get("max_duration", 0)
        skip_grammar = request.get("raw", False)

        send({"type": "started", "action": "listen"})

        try:
            # Start recording
            if not self.recorder.start():
                message = getattr(self.recorder, "last_error_message", None) or "Microphone error"
                send({"type": "error", "message": message})
                return

            # Wait for stop_event (Ctrl+C on CLI side) or max_duration
            timeout = max_duration if max_duration > 0 else 600
            stop_event.wait(timeout=timeout)

            if not self.recorder.recording:
                send({"type": "error", "message": "Recording ended unexpectedly"})
                return

            audio = self.recorder.stop()

            if len(audio) == 0 or np.max(np.abs(audio)) == 0:
                if len(audio) > 0:
                    self.recorder.reset_audio_host(close_stream=False)
                formatter = getattr(self.recorder, "no_signal_error_message", None)
                message = formatter() if callable(formatter) and len(audio) > 0 else "No audio captured"
                send({"type": "error", "message": message})
                return

            # Process audio
            processed = self.audio_processor.process(
                audio, self.config.audio.sample_rate, config=self.config
            )
            if not processed.has_speech:
                send({"type": "error", "message": "No speech detected"})
                return

            # Segment if needed
            if self.transcriber.supports_long_audio:
                segments = [processed.audio]
            else:
                segments = self.audio_processor.segment_long_audio(
                    processed.audio, self.config.audio.sample_rate,
                    segments=processed.segments,
                )

            # Transcribe under the same watchdog and filter as dictation. A
            # failed part leaves a visible gap instead of vanishing.
            all_text = []
            first_error = None
            transcribed = 0
            for i, seg in enumerate(segments):
                path = self.backup.save_processed_audio(seg)
                text, err = (
                    self._transcribe_and_validate(path, show_status=False)
                    if path else (None, "Could not save audio")
                )
                if err == NO_SPEECH:
                    continue
                if err or not text:
                    first_error = first_error or err or "Transcription failed"
                    all_text.append(gap_marker(i, len(segments)))
                    continue
                all_text.append(text)
                transcribed += 1

            if first_error and not transcribed:
                send({"type": "error", "message": first_error})
                return
            raw_text = " ".join(all_text) if all_text else None
            if not raw_text:
                send({"type": "error", "message": "No speech detected"})
                return

            # Preserve the untouched transcription for the response payload so
            # `raw_text` is actually raw (pre-dictation, pre-grammar, pre-
            # replacements). The user is dictating into a shell, so dictation
            # commands do apply on the processed text — --raw only suppresses
            # grammar correction, matching historical CLI semantics.
            original_raw = raw_text
            processed = self._apply_dictation_commands(raw_text)

            final_text = processed
            if not skip_grammar:
                self._check_grammar_connection()
                final_text = self._apply_grammar(processed)

            final_text = self._apply_replacements(final_text)

            send({"type": "done", "text": final_text, "raw_text": original_raw, "success": True})

        except Exception as e:
            send({"type": "error", "message": str(e)})
        finally:
            if self.recorder.recording:
                self.recorder.stop()
            # Re-arm the pre-recording monitor. self.recorder.start() stops it when the
            # CLI 'listen' begins; without this call it stays off until the next restart.
            try:
                self.recorder.start_monitoring()
            except Exception:
                pass
            with self._state_lock:
                self._busy = False

            self._reset_to_idle()

    def _file_has_speech(self, path: Path) -> bool:
        """Run the dictation speech check on an audio file of any format.

        A file that cannot be decoded here is passed on as speech: the engine
        reads it on its own and reports its own error.
        """
        ffmpeg = shutil.which("ffmpeg")
        if not ffmpeg:
            return True
        rate = 16000
        try:
            result = subprocess.run(
                [ffmpeg, "-nostdin", "-v", "error", "-i", str(path),
                 "-ac", "1", "-ar", str(rate), "-f", "f32le", "-"],
                capture_output=True,
                timeout=120,
            )
        except (OSError, subprocess.SubprocessError):
            return True
        if result.returncode != 0 or not result.stdout:
            return True
        audio = np.frombuffer(result.stdout, dtype=np.float32)
        return bool(self.audio_processor._detect_speech(audio, rate))

    def _cmd_transcribe(self, request: dict, send: callable, stop_event: threading.Event):
        """Transcribe an audio file."""
        if self._touch_model_activity() is False:
            send({"type": "error", "message": self._reload_failure_message()})
            return
        file_path = request.get("path", "").strip()
        if not file_path:
            send({"type": "error", "message": "No file path provided"})
            return

        path = Path(file_path)
        if not path.exists():
            send({"type": "error", "message": f"File not found: {file_path}"})
            return

        skip_grammar = request.get("raw", False)

        with self._state_lock:
            if self._busy:
                send({"type": "error", "message": "Service is busy"})
                return
            if not self._ready:
                send({"type": "error", "message": "Service not ready"})
                return
            self._busy = True

        send({"type": "started", "action": "transcribe"})

        try:
            # Whisper-family engines write a stock phrase ("Thank you.") for a
            # file with no speech, and Whisper turbo does not flag it as
            # silence. Dictation checks for speech before transcribing; a file
            # gets the same check before those engines see it.
            if (
                getattr(self.transcriber, "hallucination_prone", False)
                and self.config.audio.vad_enabled
                and not self._file_has_speech(path)
            ):
                send({"type": "error", "message": "No speech detected"})
                return
            cleaned, err = self._transcribe_and_validate(str(path), show_status=False)
            if err or not cleaned:
                message = "No speech detected" if err in (None, NO_SPEECH) else err
                send({"type": "error", "message": message})
                return

            # `lw transcribe` points at an arbitrary audio file, so the speaker
            # is almost certainly not dictating with voice commands in mind.
            # Running dictation would turn a literal "period" into a ".". Skip
            # the dictation pass entirely and only run grammar + replacements.
            original_raw = cleaned
            final_text = original_raw
            if not skip_grammar:
                self._check_grammar_connection()
                final_text = self._apply_grammar(original_raw)

            final_text = self._apply_replacements(final_text)

            send({"type": "done", "text": final_text, "raw_text": original_raw, "success": True})

        except Exception as e:
            send({"type": "error", "message": str(e)})
        finally:
            with self._state_lock:
                self._busy = False
            self._reset_to_idle()
