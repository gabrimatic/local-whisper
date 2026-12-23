# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Build and restart commands for the LocalWhisperUI Swift package."""

import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from whisper_voice.ui_bundle import (
    home_speech_binary,
    home_ui_binary,
    homebrew_ui_binary,
)

from .constants import C_DIM, C_GREEN, C_RED, C_RESET, C_YELLOW, INSTALL_BREW, get_install_method
from .lifecycle import _is_running, cmd_start, cmd_stop


def _local_whisper_ui_dir() -> Path:
    """Return the LocalWhisperUI Swift package source directory (repo root)."""
    # This file is at src/whisper_voice/cli/build.py
    # parents: [0]=cli/, [1]=whisper_voice/, [2]=src/, [3]=project root
    return Path(__file__).parent.parent.parent.parent / "LocalWhisperUI"


def _local_whisper_ui_binary() -> Path:
    """Return the expected path of the installed LocalWhisperUI binary."""
    return home_ui_binary()


def _local_whisper_speech_binary() -> Path:
    return home_speech_binary()


def _local_whisper_ui_sources_newer_than_binary() -> bool:
    """Return True if any LocalWhisperUI Swift source is newer than the installed binary."""
    binary = _local_whisper_ui_binary()
    if not binary.exists() or not _local_whisper_speech_binary().exists():
        return True
    binary_mtime = binary.stat().st_mtime
    sources_dir = _local_whisper_ui_dir() / "Sources"
    if not sources_dir.exists():
        return False
    for src in sources_dir.rglob("*.swift"):
        if src.stat().st_mtime > binary_mtime:
            return True
    return False


def _install_executable(source: Path, destination: Path) -> None:
    # Replacing the inode keeps running processes and macOS's code-signature
    # cache attached to the old executable until their next launch.
    with tempfile.NamedTemporaryFile(dir=destination.parent, prefix=f".{destination.name}-", delete=False) as file:
        temporary = Path(file.name)
    try:
        shutil.copy2(source, temporary)
        temporary.chmod(0o755)
        # copy2 keeps the build product's timestamp, and SwiftPM leaves that
        # alone when a source file changed only its timestamp (a git checkout,
        # a save without edits). Stamp the install time instead, or the
        # "sources changed" check rebuilds on every restart from then on.
        os.utime(temporary, None)
        temporary.replace(destination)
    finally:
        temporary.unlink(missing_ok=True)


_LOCAL_WHISPER_UI_INFO_PLIST = """\
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>LocalWhisperUI</string>
    <key>CFBundleIdentifier</key>
    <string>com.local-whisper.ui</string>
    <key>CFBundleName</key>
    <string>Local Whisper</string>
    <key>CFBundleVersion</key>
    <string>1.15.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.15.0</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Local Whisper uses Apple's on-device SpeechTranscriber when you select the Apple speech model.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Local Whisper checks grammar and transcription servers you set up on your own network.</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
</dict>
</plist>
"""


def _build_local_whisper_ui(swift: str) -> bool:
    """Build the LocalWhisperUI Swift package and assemble the .app bundle.

    Returns True on success, False on failure.
    """
    ui_dir = _local_whisper_ui_dir()
    if not ui_dir.exists():
        print(f"{C_RED}LocalWhisperUI directory not found: {ui_dir}{C_RESET}", file=sys.stderr)
        return False

    print(f"{C_DIM}Building LocalWhisperUI...{C_RESET}")
    result = subprocess.run(
        [swift, "build", "-c", "release"],
        cwd=str(ui_dir),
    )
    if result.returncode != 0:
        print(f"{C_RED}LocalWhisperUI build failed{C_RESET}", file=sys.stderr)
        return False

    # Assemble .app bundle
    built_binary = ui_dir / ".build" / "release" / "LocalWhisperUI"
    built_speech = ui_dir / ".build" / "release" / "LocalWhisperSpeech"
    if not built_binary.exists():
        print(f"{C_RED}Built binary not found: {built_binary}{C_RESET}", file=sys.stderr)
        return False
    if not built_speech.exists():
        print(f"{C_RED}Built speech helper not found: {built_speech}{C_RESET}", file=sys.stderr)
        return False

    macos_dir = Path.home() / ".whisper" / "LocalWhisperUI.app" / "Contents" / "MacOS"
    macos_dir.mkdir(parents=True, exist_ok=True)
    resources_dir = macos_dir.parent / "Resources"
    resources_dir.mkdir(parents=True, exist_ok=True)

    dest_binary = macos_dir / "LocalWhisperUI"
    _install_executable(built_binary, dest_binary)
    dest_speech = macos_dir / "LocalWhisperSpeech"
    _install_executable(built_speech, dest_speech)

    info_plist_path = macos_dir.parent / "Info.plist"
    info_plist_path.write_text(_LOCAL_WHISPER_UI_INFO_PLIST)

    icon_path = _local_whisper_ui_dir().parent / "src" / "whisper_voice" / "assets" / "LocalWhisper.icns"
    if icon_path.exists():
        shutil.copy2(str(icon_path), str(resources_dir / "AppIcon.icns"))

    # The type the app is set in and the layered icon that newer macOS versions use.
    bundled_resources = ui_dir / "Resources"
    if bundled_resources.exists():
        shutil.copytree(bundled_resources, resources_dir, dirs_exist_ok=True)

    print(f"{C_GREEN}LocalWhisperUI built:{C_RESET} {macos_dir.parent.parent}")
    return True


def _homebrew_ui_binary() -> Path:
    """Return the expected path of the LocalWhisperUI binary in a Homebrew Cellar install."""
    return homebrew_ui_binary()


def cmd_build():
    """Build the LocalWhisperUI Swift package."""
    if get_install_method() == INSTALL_BREW:
        # Homebrew builds the Swift UI during formula install
        cellar_bin = _homebrew_ui_binary()
        if cellar_bin.exists():
            print(f"{C_GREEN}LocalWhisperUI already installed{C_RESET} (Homebrew)")
        else:
            print(f"{C_YELLOW}LocalWhisperUI not available.{C_RESET}")
            print(f"  {C_DIM}Reinstall with: brew reinstall local-whisper{C_RESET}")
        return

    swift = shutil.which("swift")
    if not swift:
        print(f"{C_RED}swift not found - install Xcode or Xcode Command Line Tools{C_RESET}", file=sys.stderr)
        sys.exit(1)

    if not _build_local_whisper_ui(swift):
        sys.exit(1)


def cmd_restart(rebuild: bool = False):
    """Stop then start, optionally rebuilding LocalWhisperUI first."""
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
                print(f"{C_YELLOW}LocalWhisperUI sources changed - rebuilding...{C_RESET}")
            if not _build_local_whisper_ui(swift):
                sys.exit(1)

    cmd_stop()
    # Wait for lock to actually release (up to 3s)
    for _ in range(30):
        time.sleep(0.1)
        running, _ = _is_running()
        if not running:
            break
    cmd_start()
