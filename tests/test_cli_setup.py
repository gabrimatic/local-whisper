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
