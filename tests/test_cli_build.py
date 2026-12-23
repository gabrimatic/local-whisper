# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""A build or an install that fails must leave the working app alone."""

import subprocess

import pytest

from whisper_voice import ui_bundle
from whisper_voice.cli import build


def test_failed_signing_keeps_the_last_built_app(monkeypatch, tmp_path):
    ui_dir = tmp_path / "LocalWhisperUI"
    release = ui_dir / ".build" / "release"
    release.mkdir(parents=True)
    for product in build._PROGRAMS:
        (release / product).write_bytes(b"new")
    (ui_dir / "Resources").mkdir()
    (ui_dir / "Info.plist").write_text("VERSION")
    built = ui_dir / ".build" / build.APP_NAME / build.EXECUTABLE
    built.parent.mkdir(parents=True)
    built.write_bytes(b"last good")

    def fail_to_sign(command, **kwargs):
        raise subprocess.CalledProcessError(1, command, stderr="no identity found")

    monkeypatch.setattr(build.subprocess, "run", fail_to_sign)

    with pytest.raises(subprocess.CalledProcessError):
        build._assemble_app(ui_dir, ui_dir / ".build" / build.APP_NAME)

    assert built.read_bytes() == b"last good"


def test_interrupted_copy_preserves_installed_app(monkeypatch, tmp_path):
    bundled = tmp_path / "keg" / ui_bundle.APP_NAME
    installed = tmp_path / "Applications" / ui_bundle.APP_NAME
    for app, content in ((bundled, "new"), (installed, "running")):
        (app / ui_bundle.EXECUTABLE).parent.mkdir(parents=True)
        (app / ui_bundle.EXECUTABLE).write_text(content)
    monkeypatch.setattr(ui_bundle, "bundled_app", lambda: bundled)
    monkeypatch.setattr(ui_bundle, "installed_app", lambda: installed)
    # The app needs macOS 26; CI runs this test on an older one.
    monkeypatch.setattr(ui_bundle.platform, "mac_ver", lambda: ("26.0", ("", "", ""), "arm64"))

    def disk_full(command, **kwargs):
        raise subprocess.CalledProcessError(1, command)

    monkeypatch.setattr(ui_bundle.subprocess, "run", disk_full)

    with pytest.raises(subprocess.CalledProcessError):
        ui_bundle.install_app()

    assert (installed / ui_bundle.EXECUTABLE).read_text() == "running"
    assert [path.name for path in installed.parent.iterdir()] == [ui_bundle.APP_NAME]
