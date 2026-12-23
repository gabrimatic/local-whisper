# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Service readiness behavior when models are lazy-unloaded."""

import time
from types import SimpleNamespace

from whisper_voice import app_commands
from whisper_voice.app_commands import CommandsMixin
from whisper_voice.app_pipeline import PipelineMixin


class _StatusApp(CommandsMixin):
    def __init__(self, *, ready=True, model_running=False, models_loaded=False):
        self._ready = ready
        self._busy = False
        self._models_loaded = models_loaded
        self.recorder = SimpleNamespace(recording=False)
        self.transcriber = SimpleNamespace(running=lambda: model_running)
        self.config = SimpleNamespace(
            transcription=SimpleNamespace(engine="parakeet_v3"),
        )


def test_status_reports_service_ready_when_idle_model_is_unloaded(monkeypatch):
    app = _StatusApp(ready=True, model_running=False, models_loaded=False)
    messages = []

    monkeypatch.setattr(app_commands, "microphone_permission_state", lambda: "granted")
    monkeypatch.setattr(app_commands, "check_accessibility_trusted", lambda: False)

    app._cmd_status(messages.append)

    assert messages == [{
        "type": "done",
        "success": True,
        "ready": True,
        "models_loaded": False,
        "busy": False,
        "recording": False,
        "engine": "parakeet_v3",
        # An idle unload is not a problem: readiness checks must not fail on it.
        "problem": None,
        # The engine's own view, which lw doctor shows.
        "microphone": "granted",
        "accessibility": False,
    }]


def test_command_returns_error_when_model_reload_fails():
    class App(CommandsMixin):
        def _touch_model_activity(self):
            return False

    app = App()
    messages = []

    app._cmd_transcribe({"path": "/tmp/missing.wav"}, messages.append, None)

    assert messages == [{"type": "error", "message": "Model reload failed"}]


def test_retry_reloads_idle_model_before_transcribing(monkeypatch, tmp_path):
    class App(PipelineMixin):
        def __init__(self):
            import threading

            self._state_lock = threading.Lock()
            self._grammar_lock = threading.Lock()
            self._grammar_ready = False
            self._grammar_last_check = 0
            self._busy = False
            self._current_status = ""
            self.reloads = 0
            self.saved_history = []
            self.grammar = None
            self.backup = SimpleNamespace(
                get_audio=lambda: tmp_path / "last_recording.wav",
                save_text=lambda text: None,
                save_history=lambda raw, final: self.saved_history.append((raw, final)),
            )
            # "uh" is a filler in any language, so the result is "hello" even
            # when module flushing by other test files bypasses the patch below.
            self.transcriber = SimpleNamespace(transcribe=lambda path: ("uh hello", None))
            self.config = SimpleNamespace(
                grammar=SimpleNamespace(enabled=False),
                replacements=SimpleNamespace(enabled=False, rules={}),
                ui=SimpleNamespace(
                    auto_paste=False,
                    notifications_enabled=False,
                    sounds_enabled=False,
                ),
            )

        def _touch_model_activity(self):
            self.reloads += 1
            return True

        def _send_state_update(self, *args, **kwargs):
            pass

        def _send_state_done(self, *args, **kwargs):
            pass

        def _send_history_update(self):
            pass

        def _reset_to_idle(self):
            pass

    app = App()
    (tmp_path / "last_recording.wav").write_bytes(b"fake wav")

    monkeypatch.setattr("whisper_voice.app_pipeline.play_sound", lambda *args, **kwargs: None)
    monkeypatch.setattr("whisper_voice.app_pipeline.send_notification", lambda *args, **kwargs: None)
    monkeypatch.setattr("whisper_voice.app_pipeline.threading.Timer", lambda *args, **kwargs: SimpleNamespace(start=lambda: None))
    monkeypatch.setattr("whisper_voice.app_pipeline.apply_dictation_commands", lambda text: "hello")
    monkeypatch.setattr(app, "_deliver_transcription_text", lambda *args, **kwargs: True)

    app._retry(None)

    deadline = time.monotonic() + 2
    while app._busy and time.monotonic() < deadline:
        time.sleep(0.01)

    assert app.reloads == 1
    assert app.saved_history == [("uh hello", "hello")]
