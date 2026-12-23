# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Regression tests for model cache truth and inline download progress."""

import threading
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock


def _use_model_dir(monkeypatch, tmp_path):
    """Point every model path at tmp_path so no test reads or deletes real models."""
    import whisper_voice.engines.model_store as store_mod
    import whisper_voice.engines.status as status_mod

    monkeypatch.setattr(store_mod, "MODEL_DIR", tmp_path)
    monkeypatch.setattr(status_mod, "MODEL_DIR", tmp_path)
    monkeypatch.setattr(status_mod, "WHISPERKIT_LEGACY_DIR", tmp_path / "legacy-whisperkit")
    return status_mod


def _switching_app(engine="parakeet_v3", transcriber=None):
    """A SwitchingMixin host with every collaborator mocked."""
    from whisper_voice.app_switching import SwitchingMixin

    class DummyApp(SwitchingMixin):
        pass

    app = DummyApp()
    app._busy = False
    app._settings_operation_active = False
    app._state_lock = threading.Lock()
    app._engine_switch_lock = threading.Lock()
    app._download_cancel_lock = threading.Lock()
    app._download_cancel_events = {}
    app._switching_to = None
    app.config = SimpleNamespace(transcription=SimpleNamespace(engine=engine))
    app.transcriber = transcriber if transcriber is not None else SimpleNamespace(close=Mock())
    app.recorder = SimpleNamespace(recording=False)
    app.ipc = SimpleNamespace(send=Mock())
    app._current_status = "Ready"
    app._send_state_update = Mock()
    app._send_state_error = Mock()
    app._send_engines_status = Mock()
    app._send_config_snapshot = Mock()
    return app


def _fake_spec(tmp_path, *, on_disk):
    return SimpleNamespace(
        label="Test model",
        load_path=(tmp_path / "model") if on_disk else None,
        ref=SimpleNamespace(is_folder=False),
        repo="org/model",
    )


def _progress_messages(app):
    return [
        call.args[0] for call in app.ipc.send.call_args_list
        if call.args and call.args[0].get("type") == "download_progress"
    ]


def test_engine_status_rejects_incomplete_huggingface_cache(monkeypatch, tmp_path):
    status_mod = _use_model_dir(monkeypatch, tmp_path)
    monkeypatch.setattr(
        "whisper_voice.config.get_config",
        lambda: SimpleNamespace(parakeet=SimpleNamespace(model=status_mod.DEFAULT_PARAKEET_MODEL)),
    )
    cache = tmp_path / "models--mlx-community--parakeet-tdt-0.6b-v3"
    (cache / "refs").mkdir(parents=True)
    (cache / "refs" / "main").write_text("abc123", encoding="utf-8")
    # An interrupted download: a partial blob, no snapshot yet.
    (cache / "blobs").mkdir()
    (cache / "blobs" / ("0" * 64 + ".part")).write_bytes(b"x" * (2 * 1024 * 1024))

    state = status_mod.engine_model_status("parakeet_v3")

    assert state["downloaded"] is False
    assert state["download_status"] == "partial"
    assert state["size_mb"] > 0
    assert state["removable"] is False


def test_engine_status_requires_complete_snapshot_files(monkeypatch, tmp_path):
    status_mod = _use_model_dir(monkeypatch, tmp_path)
    monkeypatch.setattr(
        "whisper_voice.config.get_config",
        lambda: SimpleNamespace(parakeet=SimpleNamespace(model=status_mod.DEFAULT_PARAKEET_MODEL)),
    )
    snapshot = (
        tmp_path
        / "models--mlx-community--parakeet-tdt-0.6b-v3"
        / "snapshots"
        / "abc123"
    )
    snapshot.mkdir(parents=True)
    (snapshot / "config.json").write_text("{}", encoding="utf-8")

    # Config alone is not a model: the weights file is required too.
    assert status_mod.engine_model_status("parakeet_v3")["downloaded"] is False

    (snapshot / "model.safetensors").write_bytes(b"weights")

    state = status_mod.engine_model_status("parakeet_v3")

    assert state["downloaded"] is True
    assert state["download_status"] == "downloaded"
    assert state["size_mb"] > 0


def test_engine_status_uses_configured_qwen_model_cache(monkeypatch, tmp_path):
    status_mod = _use_model_dir(monkeypatch, tmp_path)
    monkeypatch.setattr(
        "whisper_voice.config.get_config",
        lambda: SimpleNamespace(
            qwen3_asr=SimpleNamespace(model="mlx-community/Qwen3-ASR-1.7B-8bit"),
        ),
    )
    snapshot = (
        tmp_path
        / "models--mlx-community--Qwen3-ASR-1.7B-8bit"
        / "snapshots"
        / "abc123"
    )
    snapshot.mkdir(parents=True)
    (snapshot / "config.json").write_text("{}", encoding="utf-8")
    (snapshot / "model.safetensors").write_bytes(b"weights")

    state = status_mod.engine_model_status("qwen3_asr")

    assert state["downloaded"] is True
    assert state["hf_repo"] == "mlx-community/Qwen3-ASR-1.7B-8bit"
    assert state["cache_dir"].endswith("models--mlx-community--Qwen3-ASR-1.7B-8bit")


def test_qwen_prefetch_can_target_variant_without_changing_config(monkeypatch, tmp_path):
    status_mod = _use_model_dir(monkeypatch, tmp_path)
    configured = "mlx-community/Qwen3-ASR-1.7B-bf16"
    requested = "mlx-community/Qwen3-ASR-0.6B-bf16"
    monkeypatch.setattr(
        "whisper_voice.config.get_config",
        lambda: SimpleNamespace(qwen3_asr=SimpleNamespace(model=configured)),
    )

    spec = status_mod.engine_model_spec("qwen3_asr", requested)
    state = status_mod.engine_model_status("qwen3_asr", hf_repo=requested)

    assert spec.repo == requested
    assert str(spec.storage_path).endswith("models--mlx-community--Qwen3-ASR-0.6B-bf16")
    assert state["hf_repo"] == requested
    # The configured variant is untouched.
    assert status_mod.engine_model_spec("qwen3_asr").repo == configured


def test_apple_speech_status_reports_system_managed_asset(monkeypatch):
    import whisper_voice.engines.status as status_mod

    monkeypatch.setattr(
        "whisper_voice.engines.apple_speech.apple_speech_model_status",
        lambda: {
            "availability": "installed",
            "installed": True,
            "locale": "en-US",
            "message": "Ready",
        },
    )

    state = status_mod.engine_model_status("apple_speech")

    assert state["downloaded"] is True
    assert state["download_status"] == "installed"
    assert state["managed_by"] == "apple"
    assert state["available"] is True
    assert state["removable"] is True
    assert state["locale"] == "en-US"
    assert state["cache_dir"] is None


def _make_whisperkit_model(models_dir: Path, model: str, *, complete: bool = True) -> Path:
    """Lay down one WhisperKit variant the way the downloader does: files in the
    shared repo's blob store, linked from a snapshot subfolder. config.json is
    one blob shared by every variant."""
    import os

    import whisper_voice.engines.status as status_mod

    cache = models_dir / "models--argmaxinc--whisperkit-coreml"
    blobs = cache / "blobs"
    blobs.mkdir(parents=True, exist_ok=True)
    folder = cache / "snapshots" / ("a" * 40) / status_mod.whisperkit_model_folder(model)
    required = status_mod.WHISPERKIT_REQUIRED
    for rel in required if complete else required[:2]:
        blob = blobs / ("shared-config" if rel == "config.json" else f"{model}-{rel.replace('/', '-')}")
        blob.write_bytes(b"coreml")
        link = folder / rel
        link.parent.mkdir(parents=True, exist_ok=True)
        os.symlink(os.path.relpath(blob, link.parent), link)
    return folder


def test_whisperkit_status_reports_managed_removable_cache(monkeypatch, tmp_path):
    status_mod = _use_model_dir(monkeypatch, tmp_path)
    monkeypatch.setattr(
        "whisper_voice.config.get_config",
        lambda: SimpleNamespace(whisper=SimpleNamespace(model="large-v3-v20240930")),
    )
    model_dir = _make_whisperkit_model(tmp_path, "large-v3-v20240930")

    state = status_mod.engine_model_status("whisperkit")

    assert state["downloaded"] is True
    assert state["download_status"] == "downloaded"
    assert state["size_mb"] > 0
    assert state["removable"] is True
    assert state["managed_by"] == "whisperkit"
    assert state["cache_dir"] == str(model_dir)
    # A managed download from the shared Core ML repo, like every other model.
    assert state["hf_repo"] == status_mod.WHISPERKIT_REPO
    assert state["warmed"] is False


def test_whisperkit_status_partial_when_a_coreml_package_is_missing(monkeypatch, tmp_path):
    status_mod = _use_model_dir(monkeypatch, tmp_path)
    monkeypatch.setattr(
        "whisper_voice.config.get_config",
        lambda: SimpleNamespace(whisper=SimpleNamespace(model="large-v3-v20240930")),
    )
    _make_whisperkit_model(tmp_path, "large-v3-v20240930", complete=False)

    state = status_mod.engine_model_status("whisperkit")

    assert state["downloaded"] is False
    assert state["download_status"] != "downloaded"
    assert state["removable"] is False
    assert status_mod.engine_model_load_path("whisperkit") is None


def test_whisperkit_status_missing_when_never_downloaded(monkeypatch, tmp_path):
    status_mod = _use_model_dir(monkeypatch, tmp_path)
    monkeypatch.setattr(
        "whisper_voice.config.get_config",
        lambda: SimpleNamespace(whisper=SimpleNamespace(model="large-v3-v20240930")),
    )

    state = status_mod.engine_model_status("whisperkit")

    assert state["downloaded"] is False
    assert state["download_status"] == "missing"
    assert not state["size_mb"]
    assert state["removable"] is False
    assert state["can_download"] is True
    # Still reports where the download will land so a switch can fetch it.
    assert state["cache_dir"].endswith("models--argmaxinc--whisperkit-coreml")


def test_whisperkit_remove_deletes_only_the_configured_model(monkeypatch, tmp_path):
    status_mod = _use_model_dir(monkeypatch, tmp_path)
    monkeypatch.setattr(
        "whisper_voice.config.get_config",
        lambda: SimpleNamespace(whisper=SimpleNamespace(model="large-v3-v20240930")),
    )
    target = _make_whisperkit_model(tmp_path, "large-v3-v20240930")
    other = _make_whisperkit_model(tmp_path, "tiny")
    blobs = tmp_path / "models--argmaxinc--whisperkit-coreml" / "blobs"

    assert status_mod.remove_engine_cache("whisperkit") is True
    assert not target.exists()
    # A different variant must survive, including the blob both variants use.
    assert other.exists()
    assert (other / "config.json").read_bytes() == b"coreml"
    assert (blobs / "shared-config").exists()
    assert not any(p.name.startswith("large-v3-v20240930-") for p in blobs.iterdir())
    # A second removal is a no-op, not an error.
    assert status_mod.remove_engine_cache("whisperkit") is False


def test_apple_speech_switch_prepares_asset_before_unloading_current_engine(monkeypatch):
    import whisper_voice.app_switching as switching_mod

    calls = []

    class FakeTranscriber:
        def __init__(self, engine_id):
            self.engine_id = engine_id
            self.last_error = ""

        def start(self, **kwargs):
            calls.append(("start", self.engine_id))
            return True

        def close(self):
            calls.append(("close", self.engine_id))

    app = _switching_app(transcriber=FakeTranscriber("parakeet_v3"))

    monkeypatch.setattr(
        "whisper_voice.engines.status.engine_model_status",
        Mock(return_value={"downloaded": False, "managed_by": "apple"}),
    )
    monkeypatch.setattr(switching_mod, "Transcriber", FakeTranscriber)
    monkeypatch.setattr(
        "whisper_voice.engines.apple_speech.AppleSpeechEngine",
        lambda: FakeTranscriber("apple_speech"),
    )
    monkeypatch.setattr(switching_mod, "get_config", lambda: app.config)
    monkeypatch.setattr(
        "whisper_voice.config.update_config_field",
        lambda section, key, value: setattr(app.config.transcription, key, value),
    )

    app._switch_engine("apple_speech")

    assert calls.index(("start", "apple_speech")) < calls.index(("close", "parakeet_v3"))
    assert calls[-1] == ("start", "apple_speech")


def test_progress_reporter_reports_download_bytes_and_percent():
    from whisper_voice.engines.download_progress import ProgressReporter
    from whisper_voice.engines.model_store import DownloadProgress

    messages = []
    reporter = ProgressReporter("test_model", messages.append)

    reporter.phase("preparing", kind="download")
    reporter.bytes(DownloadProgress(done_bytes=100, total_bytes=200, speed_bps=2048.0, eta_seconds=3, attempt=1))

    latest = messages[-1]
    assert latest["target"] == "test_model"
    assert latest["phase"] == "downloading"
    assert latest["bytes"] == 100
    assert latest["total"] == 200
    assert latest["percent"] == 0.5
    assert latest["eta_seconds"] == 3
    assert latest["cancelable"] is True


def test_progress_reporter_has_distinct_canceled_phase():
    from whisper_voice.engines.download_progress import ProgressReporter

    messages = []
    reporter = ProgressReporter("test_model", messages.append)

    reporter.phase("preparing", kind="download")
    reporter.finish(error="Download canceled", phase="canceled")
    # A terminal state is sent once; a later finish cannot turn it into an error.
    reporter.finish(error="late failure")

    assert messages[-1]["phase"] == "canceled"
    assert messages[-1]["error"] == "Download canceled"
    assert messages[-1]["cancelable"] is False
    assert sum(1 for m in messages if m["phase"] in ("canceled", "error", "ready")) == 1


def test_transcription_panel_does_not_optimistically_mark_engine_active():
    """A picked engine shows as switching until the service confirms it: only
    the service's engines_status marks an engine active."""
    ui = Path(__file__).resolve().parents[1] / "LocalWhisperUI" / "Sources" / "LocalWhisperUI"
    panel = (ui / "TranscriptionPanel.swift").read_text(encoding="utf-8")
    menu = (ui / "MenuBarView.swift").read_text(encoding="utf-8")
    app_state = (ui / "AppState.swift").read_text(encoding="utf-8")
    ipc_client = (ui / "IPCClient.swift").read_text(encoding="utf-8")

    # No surface writes the active engine itself.
    for source in ui.rglob("*.swift"):
        assert "transcription.engine = " not in source.read_text(encoding="utf-8"), source.name

    # Every pick goes through AppState, which records a pending switch and
    # asks the service.
    for view in (panel, menu):
        assert "appState.requestEngineSwitch(" in view
        assert "sendEngineSwitch" not in view
    request = app_state.split("func requestEngineSwitch(", 1)[1].split("\n    }\n", 1)[0]
    assert "pendingEngineSwitch = id" in request
    assert "ipcClient?.sendEngineSwitch(id)" in request
    assert "config.transcription.engine" not in request
    assert "pendingEngineSwitch ?? serviceSwitchingTo" in app_state

    # Meanwhile the card says so, and a running download can be canceled.
    assert '"Switching"' in panel
    assert "appState.cancelDownload(engine.id)" in panel
    assert 'sendAction("cancel_download", id: target)' in ipc_client


def test_canceled_downloads_do_not_render_as_failed_selection_state():
    ui = Path(__file__).resolve().parents[1] / "LocalWhisperUI" / "Sources" / "LocalWhisperUI"
    app_state = (ui / "AppState.swift").read_text(encoding="utf-8")
    shared_views = (ui / "SharedViews.swift").read_text(encoding="utf-8")
    panel = (ui / "TranscriptionPanel.swift").read_text(encoding="utf-8")
    messages = (ui / "IPCMessages.swift").read_text(encoding="utf-8")

    # Only an error is a failure.
    assert 'var isFailed: Bool { phase == "error" }' in messages

    # A cancel clears the target's error instead of recording one.
    apply = app_state.split("private func applyDownload(", 1)[1].split("\n    }\n", 1)[0]
    error_case = apply.split('case "error":', 1)[1].split('case "canceled":', 1)[0]
    canceled_case = apply.split('case "canceled":', 1)[1].split('case "ready":', 1)[0]
    assert "recordFailure(" in error_case
    assert "recordFailure(" not in canceled_case
    assert "targetErrors[target] = nil" in canceled_case
    # Like "ready", a cancel shows briefly and then clears.
    assert 'progress.phase == "ready" || progress.phase == "canceled"' in app_state

    # Its own label and tone, never the failure ones.
    assert 'case "canceled":    return "Download canceled"' in shared_views
    assert 'case "canceled": return .warning' in shared_views
    assert 'case "error":    return .danger' in shared_views
    assert 'd.phase == "ready" ? "Ready" : "Canceled"' in panel


def test_about_external_links_are_not_rendered_as_selected_state():
    root = Path(__file__).resolve().parents[1]
    about = (
        root
        / "LocalWhisperUI"
        / "Sources"
        / "LocalWhisperUI"
        / "AboutView.swift"
    ).read_text(encoding="utf-8")

    assert ".buttonStyle(.borderedProminent)" not in about


def test_permission_buttons_request_prompts_instead_of_only_opening_settings():
    root = Path(__file__).resolve().parents[1]
    ui = root / "LocalWhisperUI" / "Sources" / "LocalWhisperUI"
    onboarding = (ui / "OnboardingView.swift").read_text(encoding="utf-8")
    advanced = (ui / "AdvancedPanel.swift").read_text(encoding="utf-8")
    app_state = (ui / "AppState.swift").read_text(encoding="utf-8")
    messages = (ui / "IPCMessages.swift").read_text(encoding="utf-8")
    app_ipc = (root / "src" / "whisper_voice" / "app_ipc.py").read_text(encoding="utf-8")

    # Both permission surfaces ask the service to request each permission,
    # and show the state the service reports instead of opening Settings.
    for view in (onboarding, advanced):
        assert "appState.requestPermission(kind)" in view
        assert 'kind: "microphone"' in view
        assert 'kind: "accessibility"' in view
        assert "appState.permissionState(" in view
        assert "x-apple.systempreferences" not in view

    request = app_state.split("func requestPermission(", 1)[1].split("\n    }\n", 1)[0]
    assert 'ipcClient?.sendAction("request_\\(kind)_permission")' in request

    # The UI reads permissions_status; the service sends it and handles both requests.
    assert 'case "permissions_status":' in messages
    assert "self.permissions = status" in app_state
    assert '"type": "permissions_status"' in app_ipc
    for action in ("request_microphone_permission", "request_accessibility_permission"):
        assert action in app_ipc


def test_settings_model_downloads_stay_out_of_overlay_phase(monkeypatch, tmp_path):
    """A model download started from Settings narrates in the menu bar only:
    every state update stays in the idle phase so the dictation overlay never
    opens, while the inline bar gets real progress."""
    import whisper_voice.app_switching as switching_mod
    from whisper_voice.engines.model_store import DownloadProgress

    app = _switching_app()

    def fake_ensure(spec, *, cancel_event=None, on_progress=None):
        on_progress(DownloadProgress(50, 100, 4096.0, 1, 1))
        return tmp_path

    class FakeTranscriber:
        def __init__(self, engine_id):
            self.engine_id = engine_id
            self.last_error = ""

        def start(self, **kwargs):
            return True

        def close(self):
            pass

    monkeypatch.setattr(switching_mod, "engine_model_spec", lambda engine_id: _fake_spec(tmp_path, on_disk=False))
    monkeypatch.setattr(switching_mod, "ensure_model_spec_cached", fake_ensure)
    monkeypatch.setattr(switching_mod, "Transcriber", FakeTranscriber)
    monkeypatch.setattr(switching_mod, "get_config", lambda: app.config)
    monkeypatch.setattr("whisper_voice.config.update_config_field", lambda *args: True)

    app._switch_engine("qwen3_asr")

    assert app._send_state_update.call_args_list
    assert all(call.args[0] == "idle" for call in app._send_state_update.call_args_list)
    app._send_state_error.assert_not_called()
    phases = [m["phase"] for m in _progress_messages(app)]
    assert "downloading" in phases
    assert phases[-1] == "ready"
    assert app.transcriber.engine_id == "qwen3_asr"


def test_engine_switch_download_failure_keeps_current_engine_loaded(monkeypatch, tmp_path):
    import whisper_voice.app_switching as switching_mod
    from whisper_voice.engines.model_store import DownloadError

    message = "Test model could not be downloaded. Check your internet connection and try again."

    def failing_download(spec, *, cancel_event=None, on_progress=None):
        raise DownloadError(message, "network")

    old_transcriber = SimpleNamespace(close=Mock())
    app = _switching_app(transcriber=old_transcriber)
    monkeypatch.setattr(switching_mod, "engine_model_spec", lambda engine_id: _fake_spec(tmp_path, on_disk=False))
    monkeypatch.setattr(switching_mod, "ensure_model_spec_cached", failing_download)

    app._switch_engine("qwen3_asr")

    old_transcriber.close.assert_not_called()
    assert app.transcriber is old_transcriber
    assert app._settings_operation_active is False
    assert app._busy is False
    # The reason is shown as an error, once, in the user's words.
    app._send_state_error.assert_called_once_with(message)
    assert all(call.args[0] == "idle" for call in app._send_state_update.call_args_list)
    assert _progress_messages(app)[-1]["phase"] == "error"
    app._send_config_snapshot.assert_called_once()


def test_whisperkit_switch_install_failure_keeps_current_engine_loaded(monkeypatch):
    import whisper_voice.app_switching as switching_mod

    old_transcriber = SimpleNamespace(close=Mock())
    app = _switching_app(transcriber=old_transcriber)
    monkeypatch.setattr(
        switching_mod,
        "require_whisperkit_cli",
        Mock(side_effect=RuntimeError("brew unavailable")),
    )

    app._switch_engine("whisperkit")

    old_transcriber.close.assert_not_called()
    assert app.transcriber is old_transcriber
    assert app._settings_operation_active is False
    assert app._busy is False
    app._send_state_error.assert_called_once_with("brew unavailable")
    # Every exit re-sends the snapshot so Settings snaps back to the engine in use.
    app._send_config_snapshot.assert_called_once()


def test_engine_switch_failure_rolls_back_pending_model_config(monkeypatch, tmp_path):
    """A failed model change restores the previous model setting BEFORE the
    old engine is reloaded, so the restore loads the model that was working."""
    import whisper_voice.app_switching as switching_mod

    events = []
    old_transcriber = SimpleNamespace(close=Mock())
    app = _switching_app(engine="qwen3_asr", transcriber=old_transcriber)
    app.config.qwen3_asr = SimpleNamespace(model="new/model")

    class FakeTranscriber:
        def __init__(self, engine_id):
            self.engine_id = engine_id
            self.model = app.config.qwen3_asr.model
            self.last_error = ""
            events.append(("construct", self.model))

        def start(self, **kwargs):
            ok = self.model == "old/model"
            if not ok:
                self.last_error = "new/model could not be loaded"
            events.append(("start", self.model, ok))
            return ok

        def close(self):
            pass

    def update_config_field(section, key, value):
        events.append(("update", section, key, value))
        setattr(getattr(app.config, section), key, value)
        return True

    monkeypatch.setattr(switching_mod, "engine_model_spec", lambda engine_id: _fake_spec(tmp_path, on_disk=True))
    monkeypatch.setattr(switching_mod, "Transcriber", FakeTranscriber)
    monkeypatch.setattr(switching_mod, "get_config", lambda: app.config)
    monkeypatch.setattr("whisper_voice.config.update_config_field", update_config_field)

    app._switch_engine("qwen3_asr", ("qwen3_asr", "model", "old/model"))

    assert events == [
        ("construct", "new/model"),
        ("start", "new/model", False),
        ("update", "qwen3_asr", "model", "old/model"),
        ("construct", "old/model"),
        ("start", "old/model", True),
    ]
    old_transcriber.close.assert_called_once()
    assert app.transcriber.model == "old/model"
    assert app._models_loaded is True
    app._send_state_error.assert_called_once_with("new/model could not be loaded")
    app._send_config_snapshot.assert_called_once()


def test_settings_operation_busy_snapshot_stays_idle():
    from whisper_voice.app_ipc import IPCMixin

    class DummyApp(IPCMixin):
        pass

    sent = []
    app = DummyApp()
    app.ipc = SimpleNamespace(send=sent.append)
    app.recorder = SimpleNamespace(recording=False, duration=0.0, rms_level=0.0)
    app._busy = True
    app._settings_operation_active = True
    app._current_status = "Downloading Qwen3-ASR model..."

    app._send_state_update()

    assert sent[-1]["phase"] == "idle"
    assert sent[-1]["status_text"] == "Downloading Qwen3-ASR model..."


def test_engine_switch_registers_cancel_before_first_progress(monkeypatch, tmp_path):
    import whisper_voice.app_switching as switching_mod
    from whisper_voice.engines.model_store import DownloadCanceled, DownloadProgress

    old_transcriber = SimpleNamespace(close=Mock())
    app = _switching_app(transcriber=old_transcriber)
    cancel_seen = []

    def download_canceled_at_first_progress(spec, *, cancel_event=None, on_progress=None):
        on_progress(DownloadProgress(1, 100, 0.0, None, 1))
        app._cancel_download("qwen3_asr")
        cancel_seen.append(cancel_event.is_set())
        raise DownloadCanceled()

    monkeypatch.setattr(switching_mod, "engine_model_spec", lambda engine_id: _fake_spec(tmp_path, on_disk=False))
    monkeypatch.setattr(switching_mod, "ensure_model_spec_cached", download_canceled_at_first_progress)

    app._switch_engine("qwen3_asr")

    assert cancel_seen == [True]
    old_transcriber.close.assert_not_called()
    assert app._settings_operation_active is False
    assert app._busy is False
    assert any("download canceled" in (call.kwargs.get("status_text") or "").lower()
               for call in app._send_state_update.call_args_list)
    # A cancel is the user's choice, not an error.
    app._send_state_error.assert_not_called()
    assert _progress_messages(app)[-1]["phase"] == "canceled"
    assert app._download_cancel_events == {}


def test_transcriber_start_prefetches_managed_model_before_engine_load(monkeypatch):
    import whisper_voice.transcriber as transcriber_mod

    calls = []

    class FakeEngine:
        name = "Qwen3-ASR"

        def start(self):
            calls.append("start")
            return True

        def running(self):
            return True

        def transcribe(self, path):
            return "ok", None

        def close(self):
            pass

    monkeypatch.setattr(transcriber_mod, "create_engine", lambda engine_id: FakeEngine())
    monkeypatch.setattr(
        transcriber_mod,
        "ensure_engine_model_cached",
        lambda engine_id, **kwargs: calls.append(("ensure", engine_id)),
        raising=False,
    )

    transcriber = transcriber_mod.Transcriber(engine_id="qwen3_asr")

    assert transcriber.start() is True
    assert calls == [("ensure", "qwen3_asr"), "start"]


def test_transcriber_normalizes_string_paths_before_engine_call(monkeypatch, tmp_path):
    import whisper_voice.transcriber as transcriber_mod

    seen = []

    class FakeEngine:
        name = "Qwen3-ASR"

        def start(self):
            return True

        def running(self):
            return True

        def transcribe(self, path):
            seen.append(path)
            return "ok", None

        def close(self):
            pass

    monkeypatch.setattr(transcriber_mod, "create_engine", lambda engine_id: FakeEngine())
    monkeypatch.setattr(transcriber_mod, "ensure_engine_model_cached", lambda engine_id: None)

    transcriber = transcriber_mod.Transcriber(engine_id="qwen3_asr")
    audio_path = tmp_path / "audio.wav"

    assert transcriber.transcribe(str(audio_path)) == ("ok", None)
    assert seen == [audio_path]


def test_whisperkit_engine_start_does_not_install_cli(monkeypatch):
    import whisper_voice.engines.whisperkit as whisperkit_mod
    from whisper_voice.engines.whisperkit import WhisperKitEngine

    monkeypatch.setattr(
        whisperkit_mod,
        "get_config",
        lambda: SimpleNamespace(
            whisper=SimpleNamespace(
                url="http://localhost:50060/v1/audio/transcriptions",
                check_url="http://localhost:50060/health",
                model="large-v3-v20240930_626MB",
            ),
        ),
    )
    monkeypatch.setattr(WhisperKitEngine, "running", lambda self: False)
    monkeypatch.setattr(
        whisperkit_mod,
        "require_whisperkit_cli",
        Mock(side_effect=RuntimeError("WhisperKit CLI is not installed. Run: brew install whisperkit-cli")),
    )
    popen = Mock()
    monkeypatch.setattr(whisperkit_mod.subprocess, "Popen", popen)

    engine = WhisperKitEngine()

    assert engine.start() is False
    assert "brew install whisperkit-cli" in engine.last_error
    popen.assert_not_called()
