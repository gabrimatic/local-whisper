# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Unit tests for the IPC message protocol.

All tests are pure JSON/dict operations. No sockets are created.

The helpers below mirror the real payload shapes emitted by the service in
``src/whisper_voice/app_ipc.py`` so the tests break when the wire format drifts.
"""

import json
from types import SimpleNamespace

# ---------------------------------------------------------------------------
# Helpers: message constructors that mirror the real Python→Swift payloads.
# ---------------------------------------------------------------------------

def make_state_update(phase: str, **kwargs) -> dict:
    msg = {"type": "state_update", "phase": phase}
    msg.update(kwargs)
    return msg


def make_config_snapshot(engine: str = "qwen3_asr", backend: str = "apple_intelligence",
                         grammar_enabled: bool = False) -> dict:
    """Nested-under-'config' shape, matching `_send_config_snapshot`."""
    return {
        "type": "config_snapshot",
        "config": {
            "transcription": {"engine": engine},
            "grammar": {"backend": backend, "enabled": grammar_enabled},
            "ui": {"show_overlay": True},
            "audio": {"sample_rate": 16000},
        },
    }


def make_history_update(entries: list) -> dict:
    """Uses the 'entries' key, matching the production payload."""
    return {"type": "history_update", "entries": entries}


def make_notification(title: str, body: str) -> dict:
    return {"type": "notification", "title": title, "body": body}


# Incoming messages from Swift → Python
def make_action(action: str, id: str | None = None) -> dict:
    msg = {"type": "action", "action": action}
    if id is not None:
        msg["id"] = id
    return msg


def make_engine_switch(engine: str) -> dict:
    return {"type": "engine_switch", "engine": engine}


def make_backend_switch(backend: str) -> dict:
    return {"type": "backend_switch", "backend": backend}


def make_config_update(section: str, key: str, value) -> dict:
    return {"type": "config_update", "section": section, "key": key, "value": value}


def make_replacement_add(spoken: str, replacement: str) -> dict:
    return {"type": "replacement_add", "spoken": spoken, "replacement": replacement}


def make_replacement_remove(spoken: str) -> dict:
    return {"type": "replacement_remove", "spoken": spoken}


# ---------------------------------------------------------------------------
# JSON round-trip
# ---------------------------------------------------------------------------

class TestJsonRoundTrip:
    def test_state_update_serializes(self):
        msg = make_state_update("idle")
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "state_update"
        assert parsed["phase"] == "idle"

    def test_config_snapshot_serializes(self):
        msg = make_config_snapshot()
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "config_snapshot"
        assert "config" in parsed
        assert parsed["config"]["transcription"]["engine"] == "qwen3_asr"
        assert parsed["config"]["grammar"]["backend"] == "apple_intelligence"

    def test_history_update_serializes(self):
        entries = [{
            "id": "2026-01-01",
            "text": "Hello.",
            "timestamp": 1704067200.0,
            "audio_path": None,
        }]
        msg = make_history_update(entries)
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "history_update"
        assert len(parsed["entries"]) == 1
        assert parsed["entries"][0]["text"] == "Hello."

    def test_notification_serializes(self):
        msg = make_notification("Transcription Complete", "Hello world")
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "notification"
        assert parsed["title"] == "Transcription Complete"
        assert parsed["body"] == "Hello world"

    def test_action_message_serializes(self):
        msg = make_action("stop_recording")
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "action"
        assert parsed["action"] == "stop_recording"

    def test_cancel_download_action_serializes_target(self):
        msg = make_action("cancel_download", id="qwen3_asr")
        parsed = json.loads(json.dumps(msg))
        assert parsed == {"type": "action", "action": "cancel_download", "id": "qwen3_asr"}

    def test_engine_switch_serializes(self):
        msg = make_engine_switch("whisperkit")
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "engine_switch"
        assert parsed["engine"] == "whisperkit"

    def test_backend_switch_serializes(self):
        msg = make_backend_switch("ollama")
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "backend_switch"
        assert parsed["backend"] == "ollama"

    def test_config_update_serializes(self):
        msg = make_config_update("grammar", "enabled", True)
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "config_update"
        assert parsed["section"] == "grammar"
        assert parsed["key"] == "enabled"
        assert parsed["value"] is True

    def test_replacement_add_serializes(self):
        msg = make_replacement_add("open ai", "OpenAI")
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "replacement_add"
        assert parsed["spoken"] == "open ai"
        assert parsed["replacement"] == "OpenAI"

    def test_replacement_remove_serializes(self):
        msg = make_replacement_remove("open ai")
        parsed = json.loads(json.dumps(msg))
        assert parsed["type"] == "replacement_remove"
        assert parsed["spoken"] == "open ai"


# ---------------------------------------------------------------------------
# State phases
# ---------------------------------------------------------------------------

class TestStateUpdatePhases:
    # "speaking" is real: emitted while Kokoro TTS is playing. Drop it here and
    # the Swift overlay stops animating during speech regressions go unnoticed.
    VALID_PHASES = ["idle", "recording", "processing", "done", "error", "speaking"]

    def test_all_phases_round_trip(self):
        for phase in self.VALID_PHASES:
            msg = make_state_update(phase)
            parsed = json.loads(json.dumps(msg))
            assert parsed["phase"] == phase

    def test_done_phase_with_text(self):
        msg = make_state_update("done", text="Hello world", duration=2.5)
        parsed = json.loads(json.dumps(msg))
        assert parsed["phase"] == "done"
        assert parsed["text"] == "Hello world"
        assert parsed["duration"] == 2.5

    def test_error_phase_with_message(self):
        msg = make_state_update("error", error="Transcription failed")
        parsed = json.loads(json.dumps(msg))
        assert parsed["phase"] == "error"
        assert "error" in parsed

    def test_recording_phase_with_duration(self):
        msg = make_state_update("recording", duration=1.3)
        parsed = json.loads(json.dumps(msg))
        assert parsed["phase"] == "recording"
        assert parsed["duration"] == 1.3

    def test_speaking_phase_round_trip(self):
        msg = make_state_update("speaking", status_text="Speaking...")
        parsed = json.loads(json.dumps(msg))
        assert parsed["phase"] == "speaking"
        assert parsed["status_text"] == "Speaking..."


# ---------------------------------------------------------------------------
# config_snapshot required structure
# ---------------------------------------------------------------------------

class TestConfigSnapshot:
    def test_top_level_type(self):
        msg = make_config_snapshot()
        assert msg["type"] == "config_snapshot"

    def test_config_is_nested(self):
        msg = make_config_snapshot()
        assert "config" in msg
        assert isinstance(msg["config"], dict)

    def test_required_sections_present(self):
        msg = make_config_snapshot()
        cfg = msg["config"]
        for section in ("transcription", "grammar", "ui", "audio"):
            assert section in cfg, f"Missing config section: {section}"

    def test_grammar_enabled_is_bool(self):
        msg = make_config_snapshot(grammar_enabled=True)
        parsed = json.loads(json.dumps(msg))
        assert isinstance(parsed["config"]["grammar"]["enabled"], bool)

    def test_production_snapshot_includes_service_lifecycle_settings(self):
        from whisper_voice.app_ipc import IPCMixin
        from whisper_voice.config.schema import Config

        sent = []
        fake = SimpleNamespace(config=Config(), ipc=SimpleNamespace(send=sent.append))

        IPCMixin._send_config_snapshot(fake)

        payload = sent[-1]["config"]
        assert payload["service"]["idle_unload_minutes"] == 20
        assert payload["qwen3_asr"]["max_tokens"] == 0
        assert payload["qwen3_asr"]["use_vocabulary"] is True
        assert payload["apple_speech"] == {"locale": "en-US", "timeout": 0}


# ---------------------------------------------------------------------------
# Incoming message parsing
# ---------------------------------------------------------------------------

class TestIncomingMessageParsing:
    def test_apple_speech_locale_update_is_trimmed_and_canonicalized(self):
        from whisper_voice.app_ipc import IPCMixin

        fake = SimpleNamespace(_SHORTCUT_FIELDS=set())
        assert IPCMixin._validate_config_update(fake, "apple_speech", "locale", "  de_DE  ") == (
            "de-DE",
            None,
        )
        assert IPCMixin._validate_config_update(fake, "apple_speech", "locale", "   ") == (
            "   ",
            "Choose an Apple SpeechTranscriber locale",
        )

    def test_parse_action(self):
        raw = json.dumps({"type": "action", "action": "cancel"}) + "\n"
        msg = json.loads(raw.strip())
        assert msg["type"] == "action"
        assert msg["action"] == "cancel"

    def test_ipc_cancel_download_dispatches_to_switching_mixin(self, monkeypatch):
        from unittest.mock import Mock

        import whisper_voice.app_ipc as app_ipc
        from whisper_voice.app_ipc import IPCMixin

        class ImmediateThread:
            def __init__(self, target, args=(), kwargs=None, daemon=None):
                self.target = target
                self.args = args
                self.kwargs = kwargs or {}

            def start(self):
                self.target(*self.args, **self.kwargs)

        class FakeApp(IPCMixin):
            pass

        app = FakeApp()
        app._cancel_download = Mock()
        monkeypatch.setattr(app_ipc.threading, "Thread", ImmediateThread)

        app._handle_ipc_message(make_action("cancel_download", id="qwen3_asr"))

        app._cancel_download.assert_called_once_with("qwen3_asr")

    def test_parse_config_update_int_value(self):
        raw = json.dumps(make_config_update("qwen3_asr", "repetition_context_size", 200))
        msg = json.loads(raw)
        assert msg["value"] == 200
        assert isinstance(msg["value"], int)

    def test_parse_config_update_string_value(self):
        raw = json.dumps(make_config_update("qwen3_asr", "model", "mlx-community/Qwen3-ASR-1.7B-8bit"))
        msg = json.loads(raw)
        assert msg["value"] == "mlx-community/Qwen3-ASR-1.7B-8bit"

    def test_active_engine_model_update_reloads_engine(self, monkeypatch):
        from types import SimpleNamespace
        from unittest.mock import Mock

        import whisper_voice.app_ipc as app_ipc
        import whisper_voice.config as config_mod
        from whisper_voice.app_ipc import IPCMixin

        class ImmediateThread:
            def __init__(self, target, args=(), kwargs=None, daemon=None):
                self.target = target
                self.args = args
                self.kwargs = kwargs or {}

            def start(self):
                self.target(*self.args, **self.kwargs)

        class FakeApp(IPCMixin):
            pass

        app = FakeApp()
        app.config = SimpleNamespace(
            transcription=SimpleNamespace(engine="qwen3_asr"),
            qwen3_asr=SimpleNamespace(model="mlx-community/Qwen3-ASR-1.7B-bf16"),
        )
        app._send_config_snapshot = Mock()
        app._send_engines_status = Mock()
        app._switch_engine = Mock()

        monkeypatch.setattr(app_ipc.threading, "Thread", ImmediateThread)
        monkeypatch.setattr(app_ipc, "get_config", lambda: app.config)
        monkeypatch.setattr(config_mod, "update_config_field", Mock())

        app._handle_ipc_message(
            make_config_update("qwen3_asr", "model", "mlx-community/Qwen3-ASR-1.7B-8bit")
        )

        app._switch_engine.assert_called_once_with(
            "qwen3_asr",
            ("qwen3_asr", "model", "mlx-community/Qwen3-ASR-1.7B-bf16"),
        )
        app._send_engines_status.assert_called_once()

    def test_active_whisperkit_model_update_reloads_engine(self, monkeypatch):
        from types import SimpleNamespace
        from unittest.mock import Mock

        import whisper_voice.app_ipc as app_ipc
        import whisper_voice.config as config_mod
        from whisper_voice.app_ipc import IPCMixin

        class ImmediateThread:
            def __init__(self, target, args=(), kwargs=None, daemon=None):
                self.target = target
                self.args = args
                self.kwargs = kwargs or {}

            def start(self):
                self.target(*self.args, **self.kwargs)

        class FakeApp(IPCMixin):
            pass

        app = FakeApp()
        app.config = SimpleNamespace(
            transcription=SimpleNamespace(engine="whisperkit"),
            whisper=SimpleNamespace(model="large-v3-v20240930_turbo_632MB"),
        )
        app._send_config_snapshot = Mock()
        app._send_engines_status = Mock()
        app._switch_engine = Mock()

        monkeypatch.setattr(app_ipc.threading, "Thread", ImmediateThread)
        monkeypatch.setattr(app_ipc, "get_config", lambda: app.config)
        monkeypatch.setattr(config_mod, "update_config_field", Mock())

        app._handle_ipc_message(
            make_config_update("whisper", "model", "large-v3-v20240930_626MB")
        )

        app._switch_engine.assert_called_once_with(
            "whisperkit",
            ("whisper", "model", "large-v3-v20240930_turbo_632MB"),
        )
        # WhisperKit models are managed downloads now: the card must show
        # whether the newly chosen model is already on disk.
        app._send_engines_status.assert_called_once()

    def test_parse_config_update_bool_value(self):
        raw = json.dumps(make_config_update("grammar", "enabled", False))
        msg = json.loads(raw)
        assert msg["value"] is False

    def test_parse_replacement_add(self):
        raw = json.dumps(make_replacement_add("gonna", "going to"))
        msg = json.loads(raw)
        assert msg["type"] == "replacement_add"
        assert msg["spoken"] == "gonna"
        assert msg["replacement"] == "going to"

    def test_parse_replacement_remove(self):
        raw = json.dumps(make_replacement_remove("gonna"))
        msg = json.loads(raw)
        assert msg["type"] == "replacement_remove"
        assert msg["spoken"] == "gonna"

    def test_invalid_json_raises(self):
        bad = b"{ not valid json }\n"
        try:
            json.loads(bad.strip().decode("utf-8"))
            assert False, "Should have raised"
        except json.JSONDecodeError:
            pass  # expected


# ---------------------------------------------------------------------------
# Buffer overflow protection
# ---------------------------------------------------------------------------

class TestBufferOverflow:
    MAX_BUF = 1_048_576  # 1MB, matches ipc_server._MAX_BUF_SIZE

    def test_large_message_exceeds_limit(self):
        big_payload = "x" * (self.MAX_BUF + 1)
        assert len(big_payload.encode("utf-8")) > self.MAX_BUF

    def test_normal_message_within_limit(self):
        msg = json.dumps(make_state_update("done", text="Hello world"))
        assert len(msg.encode("utf-8")) < self.MAX_BUF

    def test_newline_framing_splits_messages(self):
        msg1 = json.dumps(make_state_update("idle")) + "\n"
        msg2 = json.dumps(make_action("stop_recording")) + "\n"
        combined = (msg1 + msg2).encode("utf-8")

        buf = combined
        messages = []
        while b"\n" in buf:
            line, buf = buf.split(b"\n", 1)
            line = line.strip()
            if line:
                messages.append(json.loads(line.decode("utf-8")))

        assert len(messages) == 2
        assert messages[0]["type"] == "state_update"
        assert messages[1]["type"] == "action"
