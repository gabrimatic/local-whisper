# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""CLI setup behavior."""

from pathlib import Path

from whisper_voice.cli import lifecycle

ROOT = Path(__file__).resolve().parents[1]


def test_start_opens_the_app_and_clears_old_login_entries(monkeypatch, tmp_path, capsys):
    """Every install starts through the app, so macOS sees one Local Whisper."""
    calls = []
    app = tmp_path / "Local Whisper.app"

    monkeypatch.setattr(lifecycle, "_is_running", lambda: (False, None))
    monkeypatch.setattr(lifecycle, "_find_pids", lambda: [])
    monkeypatch.setattr(lifecycle, "install_app", lambda: app)
    monkeypatch.setattr(lifecycle, "quit_app", lambda: calls.append("quit old"))
    monkeypatch.setattr(lifecycle, "remove_old_login_entries", lambda: calls.append("remove old entries"))
    monkeypatch.setattr(lifecycle, "record_runtime", lambda: calls.append("record runtime"))
    monkeypatch.setattr(lifecycle, "open_app", lambda path: calls.append(path))

    assert lifecycle.cmd_start()

    assert calls == ["quit old", "remove old entries", "record runtime", app]
    assert "Started" in capsys.readouterr().out


def test_source_setup_bounds_spacy_download_but_not_model_downloads():
    setup = (ROOT / "setup.sh").read_text(encoding="utf-8")
    lines = [line for line in setup.splitlines() if not line.lstrip().startswith("#")]

    # The small spaCy download keeps its time limit.
    assert "MODEL_PREP_TIMEOUT_SECONDS=180" in setup
    spacy_lines = [line for line in lines if "spacy download" in line]
    assert spacy_lines
    assert all('run_with_timeout "$MODEL_PREP_TIMEOUT_SECONDS"' in line for line in spacy_lines)

    # Speech and voice models download with no time limit: a large model on
    # an ordinary connection outlasts any limit, and it resumes next time.
    model_lines = [line for line in lines if "_prepare_models" in line]
    assert model_lines
    assert all("run_with_timeout" not in line and "timeout " not in line for line in model_lines)


def test_source_setup_uses_configured_qwen_model_for_download_and_warmup():
    """Setup fetches whatever model the config selects (any engine, any Qwen
    variant) through the app's own downloader, with no fixed time limit, and
    never loads a hardcoded model itself."""
    setup = (ROOT / "setup.sh").read_text(encoding="utf-8")

    prepare_lines = [
        line for line in setup.splitlines()
        if "_prepare_models" in line and not line.lstrip().startswith("#")
    ]
    assert prepare_lines, "setup.sh must prepare models through `lw _prepare_models`"
    assert all("run_with_timeout" not in line for line in prepare_lines)
    assert "from_pretrained(" not in setup
