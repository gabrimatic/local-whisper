# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Main dispatcher and top-level commands."""

import contextlib
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

from .build import cmd_build, cmd_restart
from .client import cmd_listen, cmd_transcribe, cmd_whisper
from .constants import (
    C_BOLD,
    C_CYAN,
    C_DIM,
    C_GREEN,
    C_RED,
    C_RESET,
    C_YELLOW,
    INSTALL_BREW,
    LOG_FILE,
    get_install_method,
)
from .doctor import _update_models, _wait_after_start, cmd_doctor, cmd_update
from .editor import cmd_config
from .history import cmd_export, cmd_stats
from .lifecycle import (
    _get_config_path,
    _is_running,
    _read_config_backend_status,
    _read_config_engine,
    cmd_start,
    cmd_status,
    cmd_stop,
)
from .models import cmd_models
from .remote import cmd_remote
from .settings import cmd_backend, cmd_engine, cmd_replace


def _print_help():
    """Print grouped help listing."""
    groups = [
        ("Service", [
            ("lw status",          "Running? PID, engine, backend, config path"),
            ("lw start",           "Open Local Whisper"),
            ("lw stop",            "Quit Local Whisper"),
            ("lw restart",         "Quit and open it again"),
            ("lw log",             "Tail service log"),
        ]),
        ("Voice", [
            ("lw whisper \"text\" [--voice N] [--speed X]", "Speak text aloud via Kokoro TTS (accepts stdin)"),
            ("lw whisper \"text\" --output FILE|-", "Write the speech as a WAV file (24 kHz mono 16-bit), - for stdout"),
            ("lw whisper --voices", "List the Kokoro voices on this Mac"),
            ("lw listen [secs] [--raw]", "Record from mic, output transcription (0 = until Ctrl+C)"),
            ("lw transcribe <file> [--raw]", "Transcribe an audio file"),
        ]),
        ("Settings", [
            ("lw engine [name]",   "Show or switch transcription engine"),
            ("lw engine qwen3_asr [1.7b|0.6b]", "Switch Qwen3-ASR and choose model size"),
            ("lw engine mlx [model]", "Switch to a model from the library (see lw models)"),
            ("lw models [download|remove NAME]", "Show where each model lives, download or remove one"),
            ("lw remote [set|preset|key|test|use]", "Use a model hosted on a server or cloud service"),
            ("lw backend [name]",  "Show or switch grammar backend"),
            ("lw replace [add|remove|on|off|import FILE]", "Manage replacement rules"),
            ("lw config [show|edit|path]", "Interactive config editor, open in $EDITOR, or print path"),
        ]),
        ("History", [
            ("lw stats",           "Show usage statistics"),
            ("lw export [opts]",   "Export transcription history (md/txt/json)"),
        ]),
        ("Maintenance", [
            ("lw setup",           "Finish first-time setup (model, app)"),
            ("lw install",         "Alias for lw setup"),
            ("lw version",         "Show version and install method"),
            ("lw update",          "Update code, deps, models, and restart"),
            ("lw doctor [--fix|--report [PATH]]", "Check system health, auto-repair, or write report"),
            ("lw build",           "Rebuild the app (source installs)"),
            ("lw uninstall",       "Completely remove Local Whisper"),
        ]),
    ]
    width = max(len(c) for _, cmds in groups for c, _ in cmds)
    for group_name, cmds in groups:
        print(f"  {C_BOLD}{group_name}{C_RESET}")
        for cmd, desc in cmds:
            print(f"    {C_CYAN}{cmd:<{width}}{C_RESET}  {C_DIM}{desc}{C_RESET}")
        print()


def cmd_version():
    """Show version and install method."""
    try:
        from whisper_voice import __version__
        method = get_install_method()
        print(f"Local Whisper {__version__} ({method})")
    except Exception:
        print("Local Whisper (version unknown)")


def cmd_log():
    """Tail the service log."""
    if not LOG_FILE.exists():
        print(f"{C_YELLOW}Log not found: {LOG_FILE}{C_RESET}")
        print(f"{C_DIM}Start the service first: lw start{C_RESET}")
        return
    print(f"{C_DIM}Tailing {LOG_FILE} (Ctrl+C to stop){C_RESET}")
    print()
    try:
        subprocess.run(["tail", "-f", str(LOG_FILE)])
    except KeyboardInterrupt:
        print()


def cmd_install():
    """Run the full setup (dependencies, models, app)."""
    if get_install_method() == INSTALL_BREW:
        _run_homebrew_setup()
        return

    project_root = Path(__file__).resolve().parents[3]
    setup_script = project_root / "setup.sh"

    if not setup_script.exists():
        print(f"{C_RED}This install does not include setup.sh.{C_RESET}")
        print(f"{C_DIM}Install with Homebrew for the guided setup path:{C_RESET}")
        print(f"{C_BOLD}  brew install gabrimatic/local-whisper/local-whisper{C_RESET}")
        print(f"{C_BOLD}  lw setup{C_RESET}")
        sys.exit(1)

    os.execvp("bash", ["bash", str(setup_script)])


def _run_homebrew_setup():
    """Guided first-time setup for Homebrew installs."""
    print()
    print(f"  {C_BOLD}╭────────────────────────────────────────╮{C_RESET}")
    print(f"  {C_BOLD}│{C_RESET}  {C_CYAN}Local Whisper{C_RESET} · First-time setup     {C_BOLD}│{C_RESET}")
    print(f"  {C_BOLD}╰────────────────────────────────────────╯{C_RESET}")
    print()
    print(f"  {C_DIM}This downloads the default speech model and opens Local Whisper.{C_RESET}")
    print()

    print(f"  {C_BOLD}1/3  Preparing config{C_RESET}")
    _ensure_config()

    print()
    print(f"  {C_BOLD}2/3  Getting the speech model ready{C_RESET}")
    _update_models()

    print()
    print(f"  {C_BOLD}3/3  Opening Local Whisper{C_RESET}")
    cmd_start()

    print()
    print(f"  {C_GREEN}{C_BOLD}Setup complete.{C_RESET}")
    print("  Local Whisper is in your menu bar and in Applications, and opens at login.")
    print("  Its welcome window asks for Microphone and Accessibility. Allow both.")
    print()
    print(f"  Then try it: {C_BOLD}double-tap Right Option, speak, tap again to stop.{C_RESET}")
    print(f"  Check health anytime: {C_BOLD}lw doctor{C_RESET}")
    print()


def _ensure_config():
    config_dir = Path.home() / ".whisper"
    config_path = config_dir / "config.toml"
    config_dir.mkdir(parents=True, exist_ok=True)
    if config_path.exists():
        print(f"  {C_GREEN}✓{C_RESET}  Config already exists")
        return

    from whisper_voice.config import DEFAULT_CONFIG
    config_path.write_text(DEFAULT_CONFIG, encoding="utf-8")
    print(f"  {C_GREEN}✓{C_RESET}  Config created at ~/.whisper/config.toml")


def _confirm_uninstall() -> bool:
    """Say what will be deleted and ask first. Anything but yes keeps it all."""
    whisper_dir = Path.home() / ".whisper"
    if whisper_dir.exists():
        history = whisper_dir / "history"
        entries = len(list(history.glob("*.txt"))) if history.is_dir() else 0
        print(f"  This deletes {C_BOLD}~/.whisper{C_RESET}: settings, downloaded models,")
        print(f"  logs, and your transcription history ({entries} saved), with its recordings.")
        print(f"  {C_DIM}To keep the history, copy it first: lw export{C_RESET}")
    else:
        print("  This removes the app, its permissions and its login item.")
    try:
        answer = input("  Uninstall Local Whisper? [y/N] ")
    except (EOFError, KeyboardInterrupt):
        print()
        answer = ""
    if answer.strip().lower() not in ("y", "yes"):
        print("  Nothing was removed.")
        return False
    print()
    return True


def _remove_app():
    """Quit the app and take it out of Applications, Login Items and Privacy."""
    from whisper_voice.ui_bundle import BUNDLE_ID, EXECUTABLE, installed_app, remove_old_login_entries

    cmd_stop()
    remove_old_login_entries()
    app = installed_app()
    if (app / EXECUTABLE).exists():
        # Only the app itself can take itself out of the login items.
        with contextlib.suppress(OSError, subprocess.SubprocessError):
            subprocess.run([str(app / EXECUTABLE), "--remove-login-item"], capture_output=True, timeout=10)
        shutil.rmtree(app, ignore_errors=True)
    subprocess.run(["/usr/bin/tccutil", "reset", "All", BUNDLE_ID], capture_output=True)
    print(f"  {C_GREEN}✓{C_RESET}  App, login item and permissions removed")


def cmd_uninstall():
    """Completely remove Local Whisper: app, permissions, config, logs, models."""
    if not _confirm_uninstall():
        return
    is_brew = get_install_method() == INSTALL_BREW
    print(f"  {C_BOLD}Uninstalling Local Whisper{' (Homebrew)' if is_brew else ''}...{C_RESET}")
    print()

    _remove_app()
    subprocess.run(["pkill", "-9", "-f", "whisperkit-cli serve"], capture_output=True)

    whisper_dir = Path.home() / ".whisper"
    if whisper_dir.exists():
        shutil.rmtree(whisper_dir)
        print(f"  {C_GREEN}✓{C_RESET}  Removed ~/.whisper (config, models, logs)")

    # Aliases that setup.sh added to shell configs
    alias_pattern = re.compile(r"^\s*#\s*Local Whisper CLI\s*$|^\s*alias (?:wh|lw)=.*local-whisper.*$")
    for rc in [Path.home() / ".zshrc", Path.home() / ".bashrc"]:
        if not rc.exists():
            continue
        lines = rc.read_text().splitlines(keepends=True)
        cleaned = [line for line in lines if not alias_pattern.match(line)]
        if len(cleaned) != len(lines):
            rc.write_text("".join(cleaned))
            print(f"  {C_GREEN}✓{C_RESET}  Removed the lw alias from {rc.name}")

    print()
    if is_brew:
        print(f"  Now run: {C_BOLD}brew uninstall local-whisper{C_RESET}")
        print(f"  {C_DIM}Optionally: brew untap gabrimatic/local-whisper{C_RESET}")
        return
    print(f"  {C_BOLD}Done.{C_RESET} Local Whisper fully removed.")
    # Surface the source-install venv path explicitly so users know what to clean up.
    venv_dir = Path(__file__).resolve().parents[3] / ".venv"
    if venv_dir.exists():
        print(f"  {C_DIM}Source-install venv preserved at {venv_dir}.{C_RESET}")
        print(f"  {C_DIM}To remove it: rm -rf {venv_dir}{C_RESET}")
    print(f"  {C_DIM}Open a new shell for alias removal to take effect.{C_RESET}")


def cmd_default():
    """Default: status + help."""
    running, pid = _is_running()
    backend = _read_config_backend_status() or "unknown"
    engine = _read_config_engine() or "unknown"
    config_path = _get_config_path()

    print()
    print(f"  {C_BOLD}╭────────────────────────────────────────╮{C_RESET}")
    print(f"  {C_BOLD}│{C_RESET}  {C_CYAN}Local Whisper{C_RESET} · CLI Controller        {C_BOLD}│{C_RESET}")
    print(f"  {C_BOLD}╰────────────────────────────────────────╯{C_RESET}")
    print()

    if running:
        pid_str = str(pid) if pid else "unknown"
        print(f"  Status:  {C_GREEN}{C_BOLD}Running{C_RESET}  {C_DIM}pid {pid_str}{C_RESET}")
    else:
        print(f"  Status:  {C_DIM}Stopped{C_RESET}")

    print(f"  Engine:  {C_CYAN}{engine}{C_RESET}")
    print(f"  Backend: {C_CYAN}{backend}{C_RESET}")
    print(f"  Config:  {C_DIM}{config_path}{C_RESET}")
    print()

    _print_help()


def cli_main():
    """Entry point for the lw command (and wh, its name before 1.16)."""
    args = sys.argv[1:]
    if Path(sys.argv[0]).name == "wh" and args[:1] != ["_run"] and sys.stderr.isatty():
        print(f"{C_DIM}wh is called lw now. Both work.{C_RESET}", file=sys.stderr)

    if not args:
        cmd_default()
        return

    cmd = args[0]
    rest = args[1:]

    if cmd == "status":
        cmd_status()
    elif cmd == "start":
        if cmd_start():
            _wait_after_start()
    elif cmd == "stop":
        cmd_stop()
    elif cmd == "restart":
        cmd_restart()
        _wait_after_start()
    elif cmd == "build":
        cmd_build()
    elif cmd == "whisper":
        cmd_whisper(rest)
    elif cmd == "listen":
        cmd_listen(rest)
    elif cmd == "transcribe":
        cmd_transcribe(rest)
    elif cmd == "backend":
        cmd_backend(rest)
    elif cmd == "engine":
        cmd_engine(rest)
    elif cmd == "remote":
        cmd_remote(rest)
    elif cmd == "models":
        cmd_models(rest)
    elif cmd == "replace":
        cmd_replace(rest)
    elif cmd == "config":
        cmd_config(rest)
    elif cmd == "update":
        if not cmd_update():
            sys.exit(1)
    elif cmd == "doctor":
        cmd_doctor(rest)
    elif cmd == "export":
        cmd_export(rest)
    elif cmd == "stats":
        cmd_stats(rest)
    elif cmd in ("setup", "install"):
        cmd_install()
    elif cmd == "uninstall":
        cmd_uninstall()
    elif cmd == "log":
        cmd_log()
    elif cmd == "version":
        cmd_version()
    elif cmd == "_run":
        from whisper_voice.app import service_main
        service_main()
    elif cmd == "_prepare_models":
        if not _update_models(required=True):
            sys.exit(1)
    elif cmd in ("-h", "--help", "help"):
        _print_help()
    else:
        print(f"{C_RED}Unknown command: {cmd}{C_RESET}", file=sys.stderr)
        print(f"{C_DIM}Run 'lw' for usage.{C_RESET}", file=sys.stderr)
        sys.exit(1)
