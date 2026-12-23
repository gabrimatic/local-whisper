# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Build Local Whisper.app from the Swift package, and restart it."""

import os
import shutil
import subprocess
import sys
import tomllib
from pathlib import Path

from whisper_voice.ui_bundle import APP_NAME, EXECUTABLE, bundled_app

from .constants import C_DIM, C_GREEN, C_RED, C_RESET, C_YELLOW, INSTALL_BREW, get_install_method
from .lifecycle import cmd_start, cmd_stop

# Build product -> name inside the app. These names are what Activity Monitor
# and System Settings show.
_PROGRAMS = {
    "LocalWhisperUI": "Local Whisper",
    "LocalWhisperEngine": "Local Whisper Engine",
    "LocalWhisperSpeech": "Local Whisper Speech",
}

# macOS ties a permission to the app's signature. Signed with a certificate it
# lasts across versions; signed ad hoc ("-") every build counts as a new app
# and macOS asks again.
_SIGN_IDENTITY_ENV = "LOCAL_WHISPER_SIGN_IDENTITY"


def _project_dir() -> Path:
    # parents: [0]=cli/, [1]=whisper_voice/, [2]=src/, [3]=project root
    return Path(__file__).resolve().parents[3]


def _local_whisper_ui_dir() -> Path:
    """Return the Swift package directory."""
    return _project_dir() / "LocalWhisperUI"


def _local_whisper_ui_sources_newer_than_binary() -> bool:
    """Return True if the app is missing or older than what it is built from."""
    built = bundled_app() / EXECUTABLE
    if not built.exists():
        return True
    built_at = built.stat().st_mtime
    ui_dir = _local_whisper_ui_dir()
    sources = [ui_dir / "Info.plist", ui_dir / "Package.swift"]
    for folder in ("Sources", "Resources", "Entitlements"):
        sources += (path for path in (ui_dir / folder).rglob("*") if path.is_file())
    return any(path.exists() and path.stat().st_mtime > built_at for path in sources)


def _assemble_app(ui_dir: Path, app: Path) -> None:
    """Put the build products, resources and signature together as ``app``."""
    fresh = app.with_name(f"new {APP_NAME}")
    shutil.rmtree(fresh, ignore_errors=True)
    programs = fresh / "Contents" / "MacOS"
    programs.mkdir(parents=True)
    for product, name in _PROGRAMS.items():
        shutil.copy(ui_dir / ".build" / "release" / product, programs / name)

    with (_project_dir() / "pyproject.toml").open("rb") as file:
        version = tomllib.load(file)["project"]["version"]
    info = (ui_dir / "Info.plist").read_text(encoding="utf-8").replace("VERSION", version)
    (fresh / "Contents" / "Info.plist").write_text(info, encoding="utf-8")

    # The type the app is set in, and its icon for current and older macOS.
    resources = fresh / "Contents" / "Resources"
    shutil.copytree(ui_dir / "Resources", resources)
    shutil.copy(_project_dir() / "src" / "whisper_voice" / "assets" / "LocalWhisper.icns", resources / "AppIcon.icns")

    identity = os.environ.get(_SIGN_IDENTITY_ENV) or "-"
    rights = ui_dir / "Entitlements"
    for part, entitlements in (
        (programs / "Local Whisper Speech", None),
        (programs / "Local Whisper Engine", rights / "Engine.entitlements"),
        (fresh, rights / "App.entitlements"),
    ):
        # The hardened runtime keeps other programs from loading code into the
        # app and using the permissions it was given.
        command = ["/usr/bin/codesign", "--force", "--timestamp=none", "--options", "runtime", "--sign", identity]
        if entitlements is not None:
            command += ["--entitlements", str(entitlements)]
        subprocess.run([*command, str(part)], check=True, capture_output=True, text=True)
    shutil.rmtree(app, ignore_errors=True)
    fresh.rename(app)


def _build_local_whisper_ui(swift: str) -> bool:
    """Build the Swift package and assemble the app. Returns True on success."""
    ui_dir = _local_whisper_ui_dir()
    if not ui_dir.exists():
        print(f"{C_RED}LocalWhisperUI directory not found: {ui_dir}{C_RESET}", file=sys.stderr)
        return False

    print(f"{C_DIM}Building {APP_NAME}...{C_RESET}")
    if subprocess.run([swift, "build", "-c", "release"], cwd=str(ui_dir)).returncode != 0:
        print(f"{C_RED}The Swift build failed{C_RESET}", file=sys.stderr)
        return False

    app = ui_dir / ".build" / APP_NAME
    try:
        _assemble_app(ui_dir, app)
    except subprocess.CalledProcessError as exc:
        print(f"{C_RED}The app could not be signed: {(exc.stderr or '').strip()}{C_RESET}", file=sys.stderr)
        return False
    except OSError as exc:
        print(f"{C_RED}The app could not be put together: {exc}{C_RESET}", file=sys.stderr)
        return False
    # Where source installs kept the menu app before it moved to Applications.
    shutil.rmtree(Path.home() / ".whisper" / "LocalWhisperUI.app", ignore_errors=True)
    print(f"{C_GREEN}Built:{C_RESET} {app}")
    return True


def cmd_build():
    """Build Local Whisper.app."""
    if get_install_method() == INSTALL_BREW:
        if (bundled_app() / EXECUTABLE).exists():
            print(f"{C_GREEN}{APP_NAME} is part of the Homebrew install{C_RESET}")
        else:
            print(f"{C_YELLOW}{APP_NAME} is missing from this install.{C_RESET}")
            print(f"  {C_DIM}Reinstall with: brew reinstall local-whisper{C_RESET}")
        return

    swift = shutil.which("swift")
    if not swift:
        print(f"{C_RED}swift not found - install Xcode or Xcode Command Line Tools{C_RESET}", file=sys.stderr)
        sys.exit(1)

    if not _build_local_whisper_ui(swift):
        sys.exit(1)


def cmd_restart(rebuild: bool = False):
    """Quit and open the app again, rebuilding it first when its sources changed."""
    is_brew = get_install_method() == INSTALL_BREW

    if not is_brew:
        needs_ui_rebuild = rebuild or _local_whisper_ui_sources_newer_than_binary()

        swift = None
        if needs_ui_rebuild:
            swift = shutil.which("swift")
            if not swift:
                print(f"{C_RED}swift not found - install Xcode or Xcode Command Line Tools{C_RESET}", file=sys.stderr)
                sys.exit(1)

        if needs_ui_rebuild:
            if not rebuild:
                print(f"{C_YELLOW}The app sources changed. Rebuilding...{C_RESET}")
            if not _build_local_whisper_ui(swift):
                sys.exit(1)

    cmd_stop()
    cmd_start()
