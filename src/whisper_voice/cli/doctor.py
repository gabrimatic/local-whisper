# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Doctor and update commands."""

import json
import os
import shlex
import shutil
import socket
import subprocess
import sys
import time
from collections.abc import Callable
from pathlib import Path

from whisper_voice.ui_bundle import preferred_ui_binary

from .constants import (
    C_BOLD,
    C_CYAN,
    C_DIM,
    C_GREEN,
    C_RED,
    C_RESET,
    C_YELLOW,
    CMD_SOCKET_PATH,
    INSTALL_BREW,
    INSTALL_SOURCE,
    LAUNCHAGENT_PLIST,
    get_install_method,
)
from .lifecycle import _get_config_path, _is_running

FORMULA_NAME = "gabrimatic/local-whisper/local-whisper"


def _doctor_pass(msg: str):
    print(f"  {C_GREEN}✓{C_RESET}  {msg}")

def _doctor_fail(msg: str, hint: str = ""):
    print(f"  {C_RED}✗{C_RESET}  {msg}")
    if hint:
        print(f"      {C_DIM}→ {hint}{C_RESET}")

def _doctor_warn(msg: str, hint: str = ""):
    print(f"  {C_YELLOW}⚠{C_RESET}  {msg}")
    if hint:
        print(f"      {C_DIM}→ {hint}{C_RESET}")

def _doctor_info(msg: str):
    print(f"  {C_DIM}›{C_RESET}  {msg}")

def _doctor_fixing(msg: str):
    print(f"      {C_CYAN}→ {msg}{C_RESET}")


def _get_macos_major() -> int | None:
    """Return the major macOS version number, or None."""
    try:
        result = subprocess.run(["sw_vers", "-productVersion"], capture_output=True, text=True)
        return int(result.stdout.strip().split(".")[0])
    except Exception:
        return None


def _get_venv_python() -> str | None:
    """Return the python interpreter for this installation."""
    if get_install_method() == INSTALL_BREW:
        return sys.executable

    # Source install: look for project venv
    try:
        project_root = Path(__file__).resolve().parents[3]
        for candidate in [
            project_root / ".venv" / "bin" / "python",
            project_root / "venv" / "bin" / "python",
        ]:
            if candidate.exists():
                return str(candidate)
    except (IndexError, OSError):
        pass
    return sys.executable


def _homebrew_update_env() -> dict[str, str]:
    """Environment for self-updating without deleting the running Cellar."""
    env = os.environ.copy()
    env.setdefault("HOMEBREW_NO_INSTALL_CLEANUP", "1")
    return env


def _homebrew_wh_binary(brew: str) -> str:
    """Return the currently linked Homebrew wh binary after an upgrade."""
    try:
        result = subprocess.run(
            [brew, "--prefix", FORMULA_NAME],
            capture_output=True,
            text=True,
        )
        if result.returncode == 0:
            candidate = Path(result.stdout.strip()) / "bin" / "wh"
            if candidate.exists():
                return str(candidate)
    except Exception:
        pass
    return shutil.which("wh") or "wh"


def cmd_doctor(args: list):
    """Check system health and optionally fix issues.

    Flags:
        --fix               Attempt automatic repair for fixable issues.
        --report [PATH]     Write a redacted, shareable diagnostic report.
                            Defaults to ~/Desktop/local-whisper-doctor.md.
    """
    fix = "--fix" in args
    report_idx = -1
    for flag in ("--report", "-r"):
        if flag in args:
            report_idx = args.index(flag)
            break
    if report_idx >= 0:
        report_path: Path
        if report_idx + 1 < len(args) and not args[report_idx + 1].startswith("-"):
            report_path = Path(args[report_idx + 1]).expanduser()
        else:
            report_path = Path.home() / "Desktop" / "local-whisper-doctor.md"
        from .doctor_report import write_doctor_report
        write_doctor_report(report_path)
        return

    core_ok = True
    install_method = get_install_method()
    python = _get_venv_python()

    print()
    print(f"  {C_BOLD}Core{C_RESET}")
    print()

    # 1. Python version
    v = sys.version_info
    if v >= (3, 11):
        _doctor_pass(f"Python {v.major}.{v.minor}.{v.micro}")
    else:
        _doctor_fail(f"Python {v.major}.{v.minor}.{v.micro}", "Python 3.11+ required")
        core_ok = False

    # 2. Virtual environment (source installs only)
    if install_method == INSTALL_SOURCE:
        project_root = Path(__file__).resolve().parents[3]
        venv_dir = project_root / ".venv"
        if venv_dir.is_dir():
            _doctor_pass("Virtual environment")
        else:
            _doctor_fail("Virtual environment not found", f"Run: python3 -m venv {venv_dir}")
            core_ok = False
    elif install_method == INSTALL_BREW:
        _doctor_pass("Homebrew installation")

    # 3. Core Python packages
    missing_pkgs = []
    for pkg in [
        "sounddevice", "numpy", "pynput", "AVFoundation", "parakeet_mlx",
        "mlx_audio", "requests", "soundfile", "misaki",
    ]:
        try:
            __import__(pkg)
        except ImportError:
            missing_pkgs.append(pkg)
    if not missing_pkgs:
        _doctor_pass("Core Python packages")
    else:
        if install_method == INSTALL_BREW:
            hint = "Run: brew reinstall local-whisper"
        elif not fix:
            hint = "Run: wh doctor --fix"
        else:
            hint = ""
        _doctor_fail(f"Missing packages: {', '.join(missing_pkgs)}", hint)
        if fix and install_method == INSTALL_SOURCE:
            project_root = Path(__file__).resolve().parents[3]
            macos_major = _get_macos_major()
            extras = "[apple-intelligence]" if macos_major and macos_major >= 26 else ""
            install_path = str(project_root) + extras
            _doctor_fixing(f"pip install -e {install_path}")
            result = subprocess.run(
                [python, "-m", "pip", "install", "-e", install_path],
                capture_output=True,
            )
            if result.returncode == 0:
                _doctor_pass("Packages installed")
            else:
                _doctor_fail("pip install failed")
                core_ok = False
        elif install_method != INSTALL_BREW:
            core_ok = False

    # 4. ffmpeg (required by parakeet-mlx for audio decoding)
    ffmpeg_found = shutil.which("ffmpeg") is not None
    if ffmpeg_found:
        _doctor_pass("ffmpeg")
    else:
        hint = "Run: brew install ffmpeg" if not fix else ""
        _doctor_fail("ffmpeg not installed", hint)
        if fix:
            _doctor_fixing("brew install ffmpeg")
            result = subprocess.run(["brew", "install", "ffmpeg"], capture_output=True)
            if result.returncode == 0:
                _doctor_pass("ffmpeg installed")
            else:
                _doctor_fail("brew install ffmpeg failed")
                core_ok = False
        else:
            core_ok = False

    # 5. espeak-ng
    espeak_found = shutil.which("espeak-ng") is not None
    if not espeak_found:
        # Check via brew even if not on PATH
        try:
            result = subprocess.run(["brew", "list", "espeak-ng"], capture_output=True)
            espeak_found = result.returncode == 0
        except Exception:
            pass
    if espeak_found:
        _doctor_pass("espeak-ng")
    else:
        hint = "Run: brew install espeak-ng" if not fix else ""
        _doctor_fail("espeak-ng not installed", hint)
        if fix:
            _doctor_fixing("brew install espeak-ng")
            result = subprocess.run(["brew", "install", "espeak-ng"], capture_output=True)
            if result.returncode == 0:
                _doctor_pass("espeak-ng installed")
            else:
                _doctor_fail("brew install espeak-ng failed")
                core_ok = False
        else:
            core_ok = False

    # 6. spaCy model (only required when TTS is on with the Kokoro voice model)
    try:
        from whisper_voice.config import load_config
        tts_enabled = load_config().tts.enabled
        tts_provider = load_config().tts.provider
    except Exception:
        tts_enabled = False
        tts_provider = "kokoro"

    if tts_enabled and tts_provider == "kokoro":
        spacy_ok = False
        try:
            result = subprocess.run(
                [python, "-c", "import spacy; spacy.load('en_core_web_sm')"],
                capture_output=True, timeout=15,
            )
            spacy_ok = result.returncode == 0
        except Exception:
            pass
        if spacy_ok:
            _doctor_pass("spaCy model (en_core_web_sm)")
        else:
            # Name the interpreter this install runs on: a bare "python" is a
            # different one for Homebrew and for a source checkout's venv.
            spacy_command = f"{shlex.quote(str(python))} -m spacy download en_core_web_sm"
            hint = f"Run: {spacy_command}" if not fix else ""
            _doctor_fail("spaCy model en_core_web_sm not found", hint)
            if fix:
                _doctor_fixing(spacy_command)
                result = subprocess.run(
                    [python, "-m", "spacy", "download", "en_core_web_sm"],
                    capture_output=True,
                )
                if result.returncode == 0:
                    _doctor_pass("spaCy model installed")
                else:
                    _doctor_fail("spaCy model download failed")
                    core_ok = False
            else:
                core_ok = False
    else:
        _doctor_info("spaCy model (only the Kokoro voice needs it)")

    # 7. Active transcription model only. Users who switch engines later
    # download + warm on that engine's first call (lazy-loaded).
    try:
        from whisper_voice.config import load_config
        active_engine = load_config().transcription.engine
    except Exception:
        active_engine = "parakeet_v3"

    try:
        from whisper_voice.engines import ENGINE_REGISTRY
        from whisper_voice.engines.status import engine_model_spec
        from whisper_voice.engines.whisperkit_runtime import (
            ensure_whisperkit_cli_installed,
            whisperkit_cli_path,
        )

        from .models import download_with_progress

        label = ENGINE_REGISTRY.get(active_engine).name if active_engine in ENGINE_REGISTRY else active_engine
        engine_ok = True
        if active_engine == "whisperkit":
            if whisperkit_cli_path():
                _doctor_pass("WhisperKit CLI (active engine)")
            else:
                hint = "Run: wh doctor --fix" if not fix else ""
                _doctor_fail("WhisperKit CLI not installed for active engine", hint)
                engine_ok = False
                if fix:
                    _doctor_fixing("brew install whisperkit-cli")
                    try:
                        ensure_whisperkit_cli_installed()
                        _doctor_pass("WhisperKit CLI installed")
                        engine_ok = True
                    except Exception as exc:
                        _doctor_fail(f"WhisperKit CLI install failed: {exc}")
                if not engine_ok:
                    core_ok = False

        if active_engine == "remote":
            from whisper_voice.engines.remote import RemoteEngine

            remote_engine = RemoteEngine()
            try:
                probe = remote_engine.probe()
            finally:
                remote_engine.close()
            if probe.ok:
                _doctor_pass(f"Remote server (active engine): {probe.message}")
            else:
                _doctor_fail(f"Remote server (active engine): {probe.message}", "Set it up with: wh remote")
                core_ok = False
        else:
            try:
                spec = engine_model_spec(active_engine)
            except ValueError as exc:
                spec = None
                _doctor_fail(f"{label} model setting is not valid: {exc}")
                core_ok = False
                engine_ok = False
            if spec is None:
                if engine_ok and active_engine != "whisperkit":
                    _doctor_info(f"Active engine '{active_engine}' manages its own model")
            elif spec.load_path is not None:
                _doctor_pass(f"{spec.label} model (active engine)")
            elif spec.ref.is_folder:
                _doctor_fail(f"{spec.label}: no usable model in {spec.storage_path}")
                core_ok = False
            else:
                hint = "Run: wh doctor --fix" if not fix else ""
                _doctor_fail(f"{spec.label} model not downloaded ({spec.repo})", hint)
                if fix:
                    _doctor_fixing(f"Downloading {spec.label}...")
                    ok, error = download_with_progress(spec)
                    if ok:
                        _doctor_pass(f"{spec.label} model downloaded")
                    else:
                        _doctor_fail(error)
                        core_ok = False
                else:
                    core_ok = False
    except Exception as exc:
        _doctor_warn(f"Could not inspect the active model: {exc}")

    # 8. The read-aloud voice model (only required when TTS is enabled)
    if tts_enabled:
        from whisper_voice.engines.status import tts_model_specs
        from whisper_voice.tts import active_tts_settings

        from .models import download_with_progress

        try:
            from whisper_voice.config import load_config as _load_config

            _provider, _model, _voice, _speed = active_tts_settings(_load_config())
            voice_specs = tts_model_specs(_provider, _model)
        except ValueError as exc:
            voice_specs = None
            _doctor_fail(f"Text-to-speech model setting is not valid: {exc}")
            core_ok = False
        missing_specs = [spec for spec in voice_specs or () if spec.load_path is None]
        if voice_specs is None:
            pass
        elif not missing_specs:
            _doctor_pass(f"{voice_specs[0].label} (text to speech)")
        else:
            hint = "Run: wh doctor --fix" if not fix else ""
            _doctor_fail(f"{voice_specs[0].label} not downloaded", hint)
            if fix:
                for spec in missing_specs:
                    _doctor_fixing(f"Downloading {spec.label}...")
                    ok, error = download_with_progress(spec)
                    if ok:
                        _doctor_pass(f"{spec.label} downloaded")
                    else:
                        _doctor_fail(error)
                        core_ok = False
            else:
                core_ok = False
    else:
        _doctor_info("Kokoro TTS model (TTS disabled, not required)")

    # 9. Config file
    config_path = _get_config_path()
    config_error = None
    if config_path.exists():
        try:
            import tomllib

            tomllib.loads(config_path.read_text(encoding="utf-8"))
        except Exception as exc:
            config_error = str(exc)
    if config_error:
        # The service runs on defaults while the file does not parse.
        _doctor_fail(
            f"Config file has a syntax error: {config_error}",
            f"Fix {config_path}; until then Local Whisper runs on default settings",
        )
        core_ok = False
    elif config_path.exists():
        _doctor_pass("Config file")
    else:
        hint = "Run: wh doctor --fix" if not fix else ""
        _doctor_fail("Config file not found", hint)
        if fix:
            _doctor_fixing("Creating default config...")
            try:
                from whisper_voice.config import CONFIG_DIR, DEFAULT_CONFIG
                CONFIG_DIR.mkdir(parents=True, exist_ok=True)
                config_path.write_text(DEFAULT_CONFIG, encoding="utf-8")
                _doctor_pass("Config file created")
            except Exception as e:
                _doctor_fail(f"Failed: {e}")
                core_ok = False
        else:
            core_ok = False

    # 10. Swift UI binary
    ui_found = preferred_ui_binary().exists()
    if ui_found:
        _doctor_pass("LocalWhisperUI.app")
    else:
        _doctor_warn("LocalWhisperUI.app not found", "Service will run headless without it")
        if fix:
            _doctor_fixing("Building Swift UI...")
            from .build import cmd_build
            cmd_build()
            if preferred_ui_binary().exists():
                _doctor_pass("LocalWhisperUI.app built")
            else:
                _doctor_warn("Swift UI build failed (service works without it)")

    # 11. LaunchAgent / Homebrew service
    brew_plist = Path.home() / "Library" / "LaunchAgents" / "homebrew.mxcl.local-whisper.plist"
    if install_method == INSTALL_BREW:
        if LAUNCHAGENT_PLIST.exists():
            _doctor_warn(
                "Source LaunchAgent also exists",
                f"Unload/remove {LAUNCHAGENT_PLIST} so macOS grants permissions to one runtime",
            )
            if fix:
                subprocess.run(["launchctl", "unload", str(LAUNCHAGENT_PLIST)], capture_output=True)
                try:
                    LAUNCHAGENT_PLIST.unlink()
                    _doctor_pass("Removed source LaunchAgent")
                except OSError as e:
                    _doctor_fail(f"Could not remove source LaunchAgent: {e}")
                    core_ok = False
        if brew_plist.exists():
            _doctor_pass("Homebrew service plist installed")
        else:
            _doctor_warn("Homebrew service not installed", "Run: brew services start local-whisper")
    else:
        if brew_plist.exists():
            _doctor_warn(
                "Homebrew LaunchAgent also exists",
                "Run ./setup.sh again or remove it so macOS grants permissions to one runtime",
            )
            if fix:
                subprocess.run(["launchctl", "unload", str(brew_plist)], capture_output=True)
                try:
                    brew_plist.unlink()
                    _doctor_pass("Removed Homebrew LaunchAgent")
                except OSError as e:
                    _doctor_fail(f"Could not remove Homebrew LaunchAgent: {e}")
                    core_ok = False
    if install_method != INSTALL_BREW and LAUNCHAGENT_PLIST.exists():
        result = subprocess.run(
            ["launchctl", "list", "com.local-whisper"],
            capture_output=True,
        )
        if result.returncode == 0:
            _doctor_pass("LaunchAgent installed and loaded")
        else:
            hint = f"Run: launchctl load {LAUNCHAGENT_PLIST}" if not fix else ""
            _doctor_warn("LaunchAgent plist exists but not loaded", hint)
            if fix:
                _doctor_fixing("launchctl load")
                load_result = subprocess.run(
                    ["launchctl", "load", str(LAUNCHAGENT_PLIST)],
                    capture_output=True,
                    text=True,
                )
                if load_result.returncode == 0:
                    _doctor_pass("LaunchAgent loaded")
                else:
                    stderr = (load_result.stderr or "").strip()
                    _doctor_fail(
                        "launchctl load failed",
                        stderr or "Check the plist and permissions manually",
                    )
                    core_ok = False
    elif install_method != INSTALL_BREW:
        _doctor_fail("LaunchAgent not installed", "Run ./setup.sh to install")
        core_ok = False

    # 11b. Service runtime identity. macOS TCC identifies the service by the
    # code hash of the binary the LaunchAgent runs. When that is a symlinked
    # Homebrew python, every Python upgrade resets Accessibility/Microphone
    # grants and leaves stale "python3.x" rows in Privacy & Security. setup.sh
    # freezes a private copy at .venv/bin/local-whisper; verify the plist uses it.
    if install_method != INSTALL_BREW and LAUNCHAGENT_PLIST.exists():
        try:
            import plistlib

            with open(LAUNCHAGENT_PLIST, "rb") as f:
                plist_args = plistlib.load(f).get("ProgramArguments", [])
            program = Path(plist_args[0]) if plist_args else None
            if program is None or not program.exists():
                _doctor_warn(
                    "Service runtime binary missing",
                    "Run ./setup.sh to rebuild the service runtime",
                )
            elif program.name != "local-whisper" or program.is_symlink():
                _doctor_warn(
                    "Service runtime identity is unstable (permission prompts return after Python upgrades)",
                    "Run ./setup.sh to switch the service to the stable runtime",
                )
            else:
                _doctor_pass("Service runtime identity stable")
        except Exception as e:
            _doctor_warn(f"Could not check service runtime identity: {e}")

    # 12. Accessibility permission
    try:
        from whisper_voice.utils import check_accessibility_trusted
        if check_accessibility_trusted():
            _doctor_pass("Accessibility permission")
        else:
            _doctor_fail("Accessibility permission not granted",
                         "System Settings → Privacy & Security → Accessibility")
            core_ok = False
    except Exception:
        _doctor_warn("Could not check Accessibility permission")

    # 13. Microphone permission
    try:
        from whisper_voice.utils import check_microphone_permission
        mic_ok, _ = check_microphone_permission()
        if mic_ok:
            _doctor_pass("Microphone permission")
        else:
            _doctor_fail("Microphone permission not granted",
                         "System Settings → Privacy & Security → Microphone")
            core_ok = False
    except Exception:
        _doctor_warn("Could not check Microphone permission")

    # 14. Service status
    running, pid = _is_running()
    if running:
        pid_str = str(pid) if pid else "unknown"
        _doctor_pass(f"Service running (pid {pid_str})")
        # The service knows when its speech engine could not start (a model
        # that does not load, for example). The remote server has its own
        # check above.
        if active_engine != "remote":
            from .client import send_service_request

            problem = (send_service_request({"action": "status"}, timeout=3.0) or {}).get("problem")
            if problem:
                _doctor_fail(f"Speech engine is not usable: {problem}", _engine_problem_hint(active_engine))
                core_ok = False
    else:
        hint = "Run: wh start" if not fix else ""
        _doctor_fail("Service not running", hint)
        if fix:
            _doctor_fixing("Starting service...")
            from .lifecycle import cmd_start
            cmd_start()
            time.sleep(2)
            running, pid = _is_running()
            if running:
                _doctor_pass(f"Service started (pid {pid})")
            else:
                _doctor_fail("Service failed to start")
                core_ok = False
        else:
            core_ok = False

    # --- Optional ---
    print()
    print(f"  {C_BOLD}Optional{C_RESET}")
    print()

    # 15 + 16. Grammar servers, at the addresses in the config (which may be
    # another machine), not a hardcoded localhost port.
    try:
        import requests

        from whisper_voice.backends.base import endpoint_location, safe_url
        from whisper_voice.config import load_config as _load_cfg

        _cfg = _load_cfg()
        for _name, _binary, _url in (
            ("Ollama", "ollama", _cfg.ollama.check_url),
            ("LM Studio", "lms", _cfg.lm_studio.check_url),
        ):
            _installed = bool(shutil.which(_binary))
            _location, _error = endpoint_location(_url)
            if _error:
                _doctor_info(f"{_name}: address not usable ({_error})")
                continue
            try:
                requests.get(_url, timeout=2, allow_redirects=False)
                _doctor_info(f"{_name} server running at {safe_url(_url)}")
            except Exception:
                if _installed:
                    _doctor_info(f"{_name} installed, server not running")
                else:
                    _doctor_info(f"{_name} not installed and no server at {safe_url(_url)}")
    except Exception:
        _doctor_info("Grammar servers could not be checked")

    # 17. Apple Intelligence
    try:
        import apple_fm_sdk as fm
        try:
            if fm.SystemLanguageModel().is_available():
                _doctor_info("Apple Intelligence available")
            else:
                _doctor_info("Apple Intelligence SDK installed, model not available")
        except Exception:
            _doctor_info("Apple Intelligence SDK installed")
    except ImportError:
        _doctor_info("Apple Intelligence SDK not installed (optional, macOS 26+)")

    # 18. WhisperKit
    try:
        from whisper_voice.engines.whisperkit_runtime import whisperkit_cli_path
    except Exception:
        def whisperkit_cli_path() -> None:
            return None

    if whisperkit_cli_path():
        _doctor_info("WhisperKit CLI installed")
    else:
        _doctor_info("WhisperKit CLI not installed (optional)")

    # Summary
    print()
    if core_ok:
        print(f"  {C_GREEN}{C_BOLD}All core checks passed.{C_RESET}")
    else:
        print(f"  {C_RED}{C_BOLD}Some core checks failed.{C_RESET}")
        if not fix:
            print(f"  {C_DIM}Run: wh doctor --fix{C_RESET}")
    print()

    sys.exit(0 if core_ok else 1)


def _apple_intelligence_extra() -> bool:
    """macOS 26 or later gets the Apple Intelligence extra, as in setup.sh."""
    import platform

    try:
        return int(platform.mac_ver()[0].split(".")[0]) >= 26
    except (ValueError, IndexError):
        return False


def _pip_target(project_root: Path) -> str:
    target = str(project_root)
    return f"{target}[apple-intelligence]" if _apple_intelligence_extra() else target


def _install_dependencies(project_root: Path, python: str):
    """Install the locked dependencies into the venv, like setup.sh."""
    uv = shutil.which("uv")
    venv = Path(python).parent.parent
    # Only ever sync into the project's own virtual environment.
    if uv and (project_root / "uv.lock").exists() and (venv / "pyvenv.cfg").exists():
        cmd = [uv, "sync", "--locked", "--no-dev", "--inexact", "--python", str(python)]
        if _apple_intelligence_extra():
            cmd.extend(["--extra", "apple-intelligence"])
        env = dict(os.environ, UV_PROJECT_ENVIRONMENT=str(venv))
        result = subprocess.run(cmd, cwd=str(project_root), env=env)
        if result.returncode == 0:
            return result
        print(f"{C_YELLOW}  Locked install failed. Falling back to pip without the lock.{C_RESET}")
    return subprocess.run([python, "-m", "pip", "install", "-e", _pip_target(project_root)])


def cmd_update(
    status_callback: Callable[[str, str], None] | None = None,
    restart_callback: Callable[[], None] | None = None,
    wait_after_restart: bool = True,
) -> bool:
    """Pull latest code, update dependencies, check model, rebuild Swift, and restart."""
    install_method = get_install_method()

    def report(phase: str, text: str):
        if status_callback is not None:
            status_callback(phase, text)

    def fail(text: str, stderr: str = "") -> bool:
        if stderr:
            print(f"{C_RED}  {text}: {stderr.strip()}{C_RESET}", file=sys.stderr)
        else:
            print(f"{C_RED}  {text}{C_RESET}", file=sys.stderr)
        report("error", text)
        return False

    if install_method == INSTALL_BREW:
        print(f"\n  {C_BOLD}1/4  Refreshing Homebrew...{C_RESET}")
        report("processing", "Updating: refreshing Homebrew...")
        brew = shutil.which("brew")
        if not brew:
            return fail("Update failed: Homebrew not found")
        brew_env = _homebrew_update_env()
        result = subprocess.run([brew, "update"], capture_output=True, text=True, env=brew_env)
        if result.returncode != 0:
            return fail("Update failed: Homebrew refresh failed", result.stderr or result.stdout)
        print(f"  {C_GREEN}Done{C_RESET}")

        print(f"\n  {C_BOLD}2/4  Upgrading Local Whisper...{C_RESET}")
        report("processing", "Updating: installing app update...")
        result = subprocess.run([brew, "upgrade", FORMULA_NAME], capture_output=True, text=True, env=brew_env)
        if result.returncode != 0:
            return fail("Update failed: Homebrew upgrade failed", result.stderr or result.stdout)
        print(f"  {C_GREEN}Done{C_RESET}")

        print(f"\n  {C_BOLD}3/4  Preparing active model...{C_RESET}")
        report("processing", "Updating: preparing active model...")
        updated_wh = _homebrew_wh_binary(brew)
        result = subprocess.run([updated_wh, "_prepare_models"], env=brew_env)
        if result.returncode != 0:
            return fail("Update failed: active model could not be prepared")

        print(f"\n  {C_BOLD}4/4  Restarting service...{C_RESET}")
        report("processing", "Updating: restarting service...")
        result = subprocess.run(
            [brew, "services", "restart", FORMULA_NAME],
            capture_output=True,
            text=True,
            env=brew_env,
        )
        if result.returncode != 0:
            return fail("Update failed: service restart failed", result.stderr or result.stdout)
        if wait_after_restart and not _wait_for_service_ready():
            return fail("Update installed, but the service did not become ready")
        print(f"\n  {C_GREEN}{C_BOLD}Update complete.{C_RESET}")
        report("done", "Update complete")
        return True

    project_root = Path(__file__).resolve().parents[3]
    python = _get_venv_python()

    # Step 1: git pull. Capture the pre-pull HEAD so a later step failure can
    # surface a "roll back to <sha>" hint rather than leaving the user guessing.
    print(f"\n  {C_BOLD}1/5  Pulling latest code...{C_RESET}")
    report("processing", "Updating: pulling latest code...")
    git = shutil.which("git")
    pre_pull_sha = None
    pulled = False
    if git:
        try:
            pre_pull_sha = subprocess.check_output(
                [git, "-C", str(project_root), "rev-parse", "HEAD"],
                text=True,
            ).strip()
        except Exception:
            pre_pull_sha = None
        fetch_result = subprocess.run(
            [git, "-C", str(project_root), "fetch", "--prune", "origin"],
        )
        if fetch_result.returncode != 0:
            return fail("Update failed: git fetch failed")
        branch_result = subprocess.run(
            [git, "-C", str(project_root), "symbolic-ref", "--short", "HEAD"],
            capture_output=True,
            text=True,
        )
        branch = branch_result.stdout.strip() if branch_result.returncode == 0 else ""
        pull_cmd = [git, "-C", str(project_root), "pull", "--ff-only"]
        if branch == "main":
            pull_cmd.extend(["origin", "main"])
        result = subprocess.run(pull_cmd)
        if result.returncode != 0:
            print(f"{C_RED}  git pull failed. Aborting update so the service stays on known-good code.{C_RESET}", file=sys.stderr)
            print(f"  {C_DIM}Resolve the issue (conflicts, auth, or network) and rerun: wh update{C_RESET}", file=sys.stderr)
            report("error", "Update failed: git pull error")
            return False
        pulled = True
        print(f"  {C_GREEN}Done{C_RESET}")
    else:
        return fail("Update failed: git not found")

    # Step 2: install the dependencies the release was tested with, the same
    # way setup.sh does: exactly uv.lock, or plain pip without upgrading when
    # uv or the lock is missing. An eager pip upgrade moved dozens of packages
    # past the lock to versions nobody had tested together.
    print(f"\n  {C_BOLD}2/5  Updating Python dependencies...{C_RESET}")
    report("processing", "Updating: installing dependencies...")
    result = _install_dependencies(project_root, python)
    if result.returncode != 0:
        print(f"{C_RED}  pip install failed{C_RESET}", file=sys.stderr)
        if pulled and pre_pull_sha and git:
            print(
                f"{C_DIM}  Local code was updated but dependencies failed. To roll back:{C_RESET}",
                file=sys.stderr,
            )
            print(
                f"{C_DIM}    git -C {project_root} reset --hard {pre_pull_sha}{C_RESET}",
                file=sys.stderr,
            )
        report("error", "Update failed: dependency install error")
        return False
    print(f"  {C_GREEN}Done{C_RESET}")

    # Step 3: check for model updates
    print(f"\n  {C_BOLD}3/5  Checking models...{C_RESET}")
    report("processing", "Updating: preparing active model...")
    if not _update_models(required=True):
        return fail("Update failed: active model could not be prepared")

    # Step 4: rebuild LocalWhisperUI if sources newer than binary
    print(f"\n  {C_BOLD}4/5  Rebuilding LocalWhisperUI if needed...{C_RESET}")
    report("processing", "Updating: rebuilding menu app...")
    from .build import _build_local_whisper_ui, _local_whisper_ui_sources_newer_than_binary
    swift = shutil.which("swift")
    needs_ui_rebuild = _local_whisper_ui_sources_newer_than_binary()

    if not swift and needs_ui_rebuild:
        return fail("Update failed: swift not found for LocalWhisperUI rebuild")
    else:
        if needs_ui_rebuild and swift:
            if not _build_local_whisper_ui(swift):
                return fail("Update failed: LocalWhisperUI build failed")
        elif not needs_ui_rebuild:
            print(f"  {C_DIM}LocalWhisperUI up to date{C_RESET}")

    # Step 5: restart the service
    print(f"\n  {C_BOLD}5/5  Restarting service...{C_RESET}")
    report("processing", "Updating: restarting service...")
    if restart_callback is not None:
        restart_callback()
        return True
    else:
        from .build import cmd_restart
        cmd_restart()
    if wait_after_restart and not _wait_for_service_ready():
        return fail("Update installed, but the service did not become ready")
    print(f"\n  {C_GREEN}{C_BOLD}Update complete.{C_RESET}")
    report("done", "Update complete")
    return True


def _update_models(required: bool = False) -> bool:
    """Make sure the active engine's model (and the Kokoro voice) is on disk.

    Downloads run to completion with progress and no fixed time limit: a
    multi-gigabyte model on an ordinary connection takes longer than any
    timeout worth choosing, and an interrupted download continues next time.
    """
    from .models import download_with_progress

    try:
        from whisper_voice.config import load_config

        config = load_config()
        active_engine = config.transcription.engine
        tts_enabled = bool(config.tts.enabled)
        from whisper_voice.tts import active_tts_settings

        tts_provider, tts_model, _voice, _speed = active_tts_settings(config)
    except Exception:
        active_engine = "parakeet_v3"
        tts_enabled = False
        tts_provider, tts_model = "kokoro", None

    ok = True

    if active_engine == "whisperkit":
        try:
            from whisper_voice.engines.whisperkit_runtime import ensure_whisperkit_cli_installed

            ensure_whisperkit_cli_installed()
        except Exception as exc:
            print(f"{C_YELLOW}  WhisperKit CLI is not installed: {exc}{C_RESET}")
            ok = False

    if active_engine == "remote":
        print(f"{C_DIM}  The remote server needs no model on this Mac.{C_RESET}")
    else:
        try:
            from whisper_voice.engines.status import engine_model_spec

            spec = engine_model_spec(active_engine)
        except ValueError as exc:
            print(f"{C_YELLOW}  The model setting is not valid: {exc}{C_RESET}")
            spec = None
            ok = False
        except Exception as exc:
            print(f"{C_YELLOW}  Could not read the model setting: {exc}{C_RESET}")
            spec = None
            ok = False
        if spec is None:
            if ok and active_engine not in ("whisperkit",):
                print(f"{C_DIM}  Active engine '{active_engine}' manages its own model.{C_RESET}")
        elif spec.load_path is not None:
            print(f"  {C_GREEN}✓{C_RESET}  {spec.label} is on this Mac")
        elif spec.ref.is_folder:
            print(f"{C_YELLOW}  No usable model in {spec.storage_path}{C_RESET}")
            ok = False
        else:
            print(f"  {C_DIM}Downloading {spec.label}{C_RESET}")
            done, error = download_with_progress(spec)
            if done:
                print(f"  {C_GREEN}✓{C_RESET}  {spec.label} downloaded")
            else:
                print(f"{C_YELLOW}  {error}{C_RESET}")
                ok = False

    if tts_enabled:
        try:
            from whisper_voice.engines.status import tts_model_specs

            voice_specs = tts_model_specs(tts_provider, tts_model)
        except ValueError as exc:
            print(f"{C_YELLOW}  The text-to-speech voice setting is not valid: {exc}{C_RESET}")
            voice_specs = []
        for spec in voice_specs:
            if spec.load_path is None:
                print(f"  {C_DIM}Downloading the {spec.label}{C_RESET}")
                done, error = download_with_progress(spec)
                if done:
                    print(f"  {C_GREEN}✓{C_RESET}  {spec.label} downloaded")
                else:
                    # The voice is optional: report it, never fail setup over it.
                    print(f"{C_YELLOW}  {error}{C_RESET}")
            else:
                print(f"  {C_GREEN}✓{C_RESET}  {spec.label} is on this Mac")
    else:
        print(f"{C_DIM}  Text-to-speech voice skipped (text-to-speech is off).{C_RESET}")

    return ok or not required


def _engine_problem_hint(engine_id: str) -> str:
    """The command that fetches a managed model's files again, if it has one."""
    try:
        from whisper_voice.engines.status import engine_model_spec

        spec = engine_model_spec(engine_id)
    except Exception:
        return ""
    if spec is None or spec.ref.is_folder or not spec.repo:
        return ""
    name = engine_id
    if engine_id == "mlx":
        from whisper_voice.config import load_config
        from whisper_voice.engines.mlx_catalog import find_mlx_model

        model = find_mlx_model(str(load_config().mlx.model))
        name = model.id if model is not None else "mlx"
    return f"If its files are damaged, fetch them again with: wh models download {name}"


def _wait_after_start() -> None:
    """Return once a just-started service takes commands.

    `wh start`, `wh restart` and `wh backend` used to return right after
    asking launchd to start the service, so the next command in a script
    raced the new process and reported "Service not running".
    """
    # launchd waits up to 10 s before it starts the service again, so 25 s
    # without a process means it did not start.
    if _wait_for_service_ready(notice_after=8.0, down_limit=25.0):
        return
    running, _ = _is_running()
    if not running:
        print(f"{C_RED}The service did not start. See: wh log{C_RESET}", file=sys.stderr)
        sys.exit(1)
    from .client import send_service_request

    status = send_service_request({"action": "status"}, timeout=2.0) or {}
    if not status.get("ready"):
        # Up but not taking commands yet, for example while it downloads the
        # speech model on a first start.
        print(f"{C_DIM}  The service is still starting. Follow it with: wh log{C_RESET}")


def _wait_for_service_ready(
    timeout: float = 180.0,
    notice_after: float | None = None,
    down_limit: float | None = None,
) -> bool:
    """Wait until the restarted service reports that it can accept commands.

    ``notice_after`` prints one line when the wait runs longer than that many
    seconds, so a start that first downloads a model is not a silent pause.
    ``down_limit`` stops the wait when no service process has been up for
    that many seconds in a row: it is not starting, so there is nothing to
    wait for.
    """
    started = time.monotonic()
    deadline = started + timeout
    last_error = None
    down_since = started
    while time.monotonic() < deadline:
        if notice_after is not None and time.monotonic() - started >= notice_after:
            print(f"{C_DIM}  Still starting. A missing speech model downloads first; follow it with: wh log{C_RESET}")
            notice_after = None
        running, _ = _is_running()
        if not running:
            if down_limit is not None and time.monotonic() - down_since >= down_limit:
                return False
            time.sleep(0.5)
            continue
        down_since = time.monotonic()
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
                sock.settimeout(2.0)
                sock.connect(CMD_SOCKET_PATH)
                sock.sendall(b'{"action":"status"}\n')
                buf = b""
                while b"\n" not in buf:
                    chunk = sock.recv(4096)
                    if not chunk:
                        break
                    buf += chunk
                if b"\n" in buf:
                    payload = json.loads(buf.split(b"\n", 1)[0].decode("utf-8"))
                    if payload.get("ready") is True:
                        problem = payload.get("problem")
                        if problem:
                            # The service is up but its engine is not usable.
                            print(f"{C_YELLOW}  {problem}{C_RESET}", file=sys.stderr)
                            return False
                        print(f"  {C_GREEN}Service ready{C_RESET}")
                        return True
        except Exception as exc:
            last_error = exc
        time.sleep(0.5)
    if last_error:
        print(f"{C_YELLOW}  Service readiness check timed out: {last_error}{C_RESET}", file=sys.stderr)
    return False
