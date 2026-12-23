# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""The Mac app: where it lives, how it gets there, and what it runs.

Local Whisper.app in Applications starts the voice engine as its child, so
macOS shows the app's name and icon for every permission and login item. The
engine and the ``lw`` command use this module to install, open and stop it.
"""

import contextlib
import filecmp
import os
import platform
import shutil
import signal
import subprocess
import sys
import time
from pathlib import Path

from ._install import INSTALL_BREW, get_install_method

APP_NAME = "Local Whisper.app"
BUNDLE_ID = "com.local-whisper.ui"
EXECUTABLE = "Contents/MacOS/Local Whisper"

# Set by the app for the engine it starts, to the path of the app.
APP_ENV = "LOCAL_WHISPER_APP"
# The engine leaves with this code when it wants to be started again.
RESTART_CODE = 75

# Login entries of earlier versions, which started the service as "wh" or
# "python" and competed with each other for the service lock.
OLD_LOGIN_LABELS = (
    "sh.brew.local-whisper",
    "homebrew.mxcl.local-whisper",
    "com.local-whisper",
    "info.gabrimatic.local-whisper",
)


def is_service_command(command: str) -> bool:
    """True for the command line of a running engine, of any version."""
    if f"{APP_NAME}/Contents/MacOS/Local Whisper Engine" in command:
        return True
    return "local-whisper" in command and any(
        name in command for name in ("/lw _run", " lw _run", "/wh _run", " wh _run")
    )


def bundled_app() -> Path:
    """The app this install ships: in the Homebrew keg, or the local build."""
    if get_install_method() == INSTALL_BREW:
        return Path(sys.prefix).parent / APP_NAME
    return Path(__file__).resolve().parents[2] / "LocalWhisperUI" / ".build" / APP_NAME


def installed_app() -> Path:
    """The app in Applications, or where it belongs when it is not there yet."""
    shared = Path("/Applications")
    personal = Path.home() / "Applications"
    for folder in (shared, personal):
        if (folder / APP_NAME / EXECUTABLE).exists():
            return folder / APP_NAME
    return (shared if os.access(shared, os.W_OK) else personal) / APP_NAME


def running_under_app() -> bool:
    """True inside the engine the app started."""
    return bool(os.environ.get(APP_ENV))


def is_current(installed: Path, bundled: Path) -> bool:
    """True when the installed app is the one this version ships."""
    for part in (EXECUTABLE, "Contents/MacOS/Local Whisper Engine", "Contents/_CodeSignature/CodeResources"):
        try:
            if not filecmp.cmp(installed / part, bundled / part, shallow=False):
                return False
        except OSError:
            return False
    return True


def _show_only(app: Path) -> None:
    """Make ``app`` the one macOS shows for this name and icon.

    Before 1.16 the Homebrew folder and ~/.whisper held a menu app of the same
    identity, and macOS can go on showing its old icon in prompts and lists.
    """
    register = Path(
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    )
    old = [Path.home() / ".whisper" / "LocalWhisperUI.app"]
    if get_install_method() == INSTALL_BREW:
        old += Path(sys.prefix).parent.parent.glob("*/LocalWhisperUI.app")
    with contextlib.suppress(OSError):
        subprocess.run([str(register), "-u", *map(str, old)], capture_output=True)
        subprocess.run([str(register), "-f", str(app)], capture_output=True)


def install_app() -> Path | None:
    """Put this version's app into Applications. None when there is no app."""
    if int((platform.mac_ver()[0] or "0").split(".")[0]) < 26:
        return None
    bundled = bundled_app()
    target = installed_app()
    if not (bundled / EXECUTABLE).exists():
        return target if (target / EXECUTABLE).exists() else None
    if is_current(target, bundled):
        return target

    target.parent.mkdir(parents=True, exist_ok=True)
    fresh = target.with_name(f".{os.getpid()}-new {APP_NAME}")
    old = target.with_name(f".{os.getpid()}-old {APP_NAME}")
    try:
        subprocess.run(["/usr/bin/ditto", str(bundled), str(fresh)], check=True, capture_output=True)
        # Swapped by name, so a half-copied app is never in place.
        if target.exists():
            target.rename(old)
        fresh.rename(target)
    finally:
        for leftover in (fresh, old):
            shutil.rmtree(leftover, ignore_errors=True)
    _show_only(target)
    return target


def record_runtime() -> None:
    """Tell the app which engine to run: this install's."""
    prefix = Path(sys.prefix)
    if get_install_method() == INSTALL_BREW:
        # The keg path changes with every version, the opt link does not.
        keg = prefix.parent
        prefix = keg.parent.parent.parent / "opt" / "local-whisper" / "libexec"
    folder = Path.home() / ".whisper"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "runtime").write_text(f"{prefix}\n", encoding="utf-8")


def open_app(app: Path) -> None:
    subprocess.run(["/usr/bin/open", str(app)], check=True, capture_output=True)


def app_pids(include_old: bool = True) -> list[int]:
    """Running copies of the app, with the separate menu app of older versions."""
    try:
        listing = subprocess.run(
            ["ps", "-axo", "pid=,uid=,comm="], capture_output=True, text=True, timeout=3
        ).stdout
    except (OSError, subprocess.SubprocessError):
        return []
    names = [f"/{APP_NAME}/{EXECUTABLE}"]
    if include_old:
        names.append("/LocalWhisperUI.app/Contents/MacOS/LocalWhisperUI")
    pids = []
    for line in listing.splitlines():
        fields = line.strip().split(None, 2)
        if len(fields) == 3 and int(fields[1]) == os.getuid() and fields[2].endswith(tuple(names)):
            pids.append(int(fields[0]))
    return pids


def quit_app(timeout: float = 9.0) -> bool:
    """Quit the app, which stops its engine first. True when one was running."""
    pids = app_pids()
    for pid in pids:
        with contextlib.suppress(OSError):
            os.kill(pid, signal.SIGTERM)
    deadline = time.monotonic() + timeout
    while app_pids() and time.monotonic() < deadline:
        time.sleep(0.1)
    for pid in app_pids():
        with contextlib.suppress(OSError):
            os.kill(pid, signal.SIGKILL)
    return bool(pids)


def reopen_when_quit(app: Path, pid: int) -> None:
    """Open ``app`` as soon as the running copy ``pid`` has quit, and quit it."""
    subprocess.Popen(
        ["/bin/sh", "-c", 'while kill -0 "$0" 2>/dev/null; do sleep 0.2; done; /usr/bin/open "$1"', str(pid), str(app)],
        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        start_new_session=True,
    )
    os.kill(pid, signal.SIGTERM)


def old_login_entries() -> list[Path]:
    folder = Path.home() / "Library" / "LaunchAgents"
    return [path for label in OLD_LOGIN_LABELS if (path := folder / f"{label}.plist").exists()]


def remove_old_login_entries() -> list[str]:
    """Remove the login entries earlier versions wrote. Returns their labels."""
    removed = []
    for plist in old_login_entries():
        # The file first: ending the job also ends the caller when it is part of it.
        with contextlib.suppress(OSError):
            plist.unlink()
            removed.append(plist.stem)
        subprocess.run(
            ["/bin/launchctl", "bootout", f"gui/{os.getuid()}/{plist.stem}"], capture_output=True
        )
    return removed
