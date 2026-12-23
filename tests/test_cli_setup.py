# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""CLI setup behavior."""

from pathlib import Path
from types import SimpleNamespace

from whisper_voice.cli import lifecycle

ROOT = Path(__file__).resolve().parents[1]


def test_homebrew_start_uses_brew_services_without_existing_plist(monkeypatch, capsys):
    """Homebrew installs should create/start the service through brew services."""
    calls = []

    def fake_run(cmd, capture_output=False):
        calls.append((cmd, capture_output))
        return SimpleNamespace(returncode=0, stderr=b"")

    monkeypatch.setattr(lifecycle, "get_install_method", lambda: lifecycle.INSTALL_BREW)
    monkeypatch.setattr(lifecycle, "_is_running", lambda: (False, None))
    monkeypatch.setattr(lifecycle.subprocess, "run", fake_run)

    lifecycle.cmd_start()

    assert calls == [(["brew", "services", "start", "local-whisper"], True)]
    assert "via brew services" in capsys.readouterr().out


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
    assert prepare_lines, "setup.sh must prepare models through `wh _prepare_models`"
    assert all("run_with_timeout" not in line for line in prepare_lines)
    assert "from_pretrained(" not in setup
