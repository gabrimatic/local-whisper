# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Putting Local Whisper.app into Applications."""

from whisper_voice import ui_bundle


def _app(path, content):
    for part in (ui_bundle.EXECUTABLE, "Contents/MacOS/Local Whisper Engine", "Contents/_CodeSignature/CodeResources"):
        (path / part).parent.mkdir(parents=True, exist_ok=True)
        (path / part).write_text(content)
    return path


def _places(monkeypatch, tmp_path):
    bundled = tmp_path / "keg" / ui_bundle.APP_NAME
    installed = tmp_path / "Applications" / ui_bundle.APP_NAME
    monkeypatch.setattr(ui_bundle, "bundled_app", lambda: bundled)
    monkeypatch.setattr(ui_bundle, "installed_app", lambda: installed)
    # The app needs macOS 26; CI runs these tests on an older one.
    monkeypatch.setattr(ui_bundle.platform, "mac_ver", lambda: ("26.0", ("", "", ""), "arm64"))
    return bundled, installed


def test_install_app_replaces_another_version(monkeypatch, tmp_path):
    bundled, installed = _places(monkeypatch, tmp_path)
    _app(bundled, "new")
    _app(installed, "old")

    assert ui_bundle.install_app() == installed
    assert (installed / ui_bundle.EXECUTABLE).read_text() == "new"
    assert [path.name for path in installed.parent.iterdir()] == [ui_bundle.APP_NAME]


def test_install_app_keeps_the_app_that_is_there_without_a_bundled_one(monkeypatch, tmp_path):
    _, installed = _places(monkeypatch, tmp_path)
    _app(installed, "old")

    assert ui_bundle.install_app() == installed
    assert (installed / ui_bundle.EXECUTABLE).read_text() == "old"


def test_install_app_returns_none_when_there_is_no_app(monkeypatch, tmp_path):
    _places(monkeypatch, tmp_path)

    assert ui_bundle.install_app() is None
