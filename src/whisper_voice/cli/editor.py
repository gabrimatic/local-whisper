# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Interactive config editor and config command."""

import math
import os
import shutil
import subprocess
import sys

from .constants import C_DIM, C_GREEN, C_RED, C_RESET, C_YELLOW
from .lifecycle import _get_config_path


def _interactive_config() -> None:
    """Compact inline interactive config editor. No full-screen takeover."""
    import select as _select
    import termios
    import tty

    config_path = _get_config_path()
    if not config_path.exists():
        print(f"{C_YELLOW}Config not found: {config_path}{C_RESET}")
        return

    try:
        import tomllib
        with open(config_path, 'rb') as f:
            data = tomllib.load(f)
    except Exception as e:
        print(f"{C_RED}Error reading config: {e}{C_RESET}")
        return

    def _get(section, key, default):
        return data.get(section, {}).get(key, default)

    def _validate_shortcut_value(value: str):
        from whisper_voice.shortcuts import validate_shortcut
        return validate_shortcut(value)

    def _validate_tts_voice(value: str):
        from whisper_voice.tts.voices import VoiceError, check_voice, installed_voices

        try:
            available = installed_voices(_get("kokoro_tts", "model", "mlx-community/Kokoro-82M-bf16"))
        except VoiceError:
            return None  # Model not on disk yet: nothing to check against.
        try:
            check_voice(value.strip(), available)
        except VoiceError as exc:
            return str(exc)
        return None

    def _validate_named_voice(provider: str):
        def check(value: str):
            from whisper_voice.engines.status import phonon_voices_spec
            from whisper_voice.tts.kokoro_tts import phonon_voices_in

            path = phonon_voices_spec().load_path
            if path is None:
                return None  # Voices not on disk yet: nothing to check against.
            if value.strip() not in phonon_voices_in(path):
                return f"Unknown {provider.capitalize()} voice '{value.strip()}'. List them with: wh whisper --voices"
            return None
        return check

    def _validate_tts_speed(value):
        try:
            parse_tts_speed(value)
        except ValueError as exc:
            return str(exc)
        return None

    def _validate_range(label: str, low: float, high: float | None = None):
        """The loader's own limits: a value outside them is replaced by the
        default when the service reads the config, so refuse it here."""
        def check(value):
            if not math.isfinite(value) or value < low or (high is not None and value > high):
                limit = f"from {low:g} to {high:g}" if high is not None else f"{low:g} or more"
                return f"{label} must be {limit}, got {value:g}."
            return None
        return check

    def _validate_double_tap(value):
        if not math.isfinite(value) or value <= 0:
            return f"Double-tap must be more than 0 seconds, got {value:g}."
        return None

    def _validate_remote_url(value: str):
        from whisper_voice.engines.remote_support import RemoteConfigError, resolve_endpoint

        if not value.strip():
            return None
        try:
            resolve_endpoint(value)
        except RemoteConfigError as exc:
            return str(exc)
        return None

    from whisper_voice.config.schema import DEFAULT_TTS_VOICE, TTS_SPEED_MAX, TTS_SPEED_MIN, parse_tts_speed
    from whisper_voice.engines import ENGINE_REGISTRY
    from whisper_voice.engines.mlx_catalog import mlx_model_ids

    _HOTKEY_OPTIONS = [
        "alt_r", "alt_l", "ctrl_r", "ctrl_l", "cmd_r", "cmd_l",
        "shift_r", "shift_l", "caps_lock",
    ] + [f"f{n}" for n in range(1, 13)]

    ITEMS = [
        {"type": "header",  "label": "Recording"},
        {"type": "choice",  "label": "Hotkey",          "section": "hotkey",        "key": "key",                    "value": _get("hotkey", "key", "alt_r"),                         "options": _HOTKEY_OPTIONS},
        {"type": "float",   "label": "Double-tap",       "section": "hotkey",        "key": "double_tap_threshold",   "value": _get("hotkey", "double_tap_threshold", 0.4),            "hint": "sec", "validate": _validate_double_tap},
        {"type": "float",   "label": "Hold threshold",   "section": "hotkey",        "key": "hold_threshold",         "value": _get("hotkey", "hold_threshold", 0.0),                  "hint": "sec  0=double-tap", "validate": _validate_range("Hold threshold", 0)},
        {"type": "header",  "label": "Transcription"},
        {"type": "choice",  "label": "Engine",           "section": "transcription", "key": "engine",                 "value": _get("transcription", "engine", "parakeet_v3"),        "options": list(ENGINE_REGISTRY)},
        {"type": "choice",  "label": "Qwen model",       "section": "qwen3_asr",     "key": "model",                  "value": _get("qwen3_asr", "model", "mlx-community/Qwen3-ASR-1.7B-bf16"), "options": ["mlx-community/Qwen3-ASR-1.7B-bf16", "mlx-community/Qwen3-ASR-0.6B-bf16"]},
        {"type": "bool",    "label": "Qwen vocabulary",  "section": "qwen3_asr",     "key": "use_vocabulary",         "value": _get("qwen3_asr", "use_vocabulary", True),              "hint": "context/hotwords"},
        {"type": "choice",  "label": "Library model",    "section": "mlx",           "key": "model",                  "value": _get("mlx", "model", "fluid-speech-pro"),              "options": list(mlx_model_ids())},
        {"type": "string",  "label": "Library language", "section": "mlx",           "key": "language",               "value": _get("mlx", "language", "auto"),                        "hint": "auto  en  de  fa"},
        {"type": "bool",    "label": "Library clean",    "section": "mlx",           "key": "clean_mode",             "value": _get("mlx", "clean_mode", True),                        "hint": "model drops fillers"},
        {"type": "header",  "label": "Remote server"},
        {"type": "string",  "label": "Address",          "section": "remote",        "key": "base_url",               "value": _get("remote", "base_url", ""),                         "hint": "https://server/v1", "validate": _validate_remote_url},
        {"type": "string",  "label": "Model",            "section": "remote",        "key": "model",                  "value": _get("remote", "model", "")},
        {"type": "string",  "label": "Language",         "section": "remote",        "key": "language",               "value": _get("remote", "language", "auto"),                     "hint": "auto  en  de  fa"},
        {"type": "header",  "label": "Grammar"},
        {"type": "bool",    "label": "Enabled",          "section": "grammar",       "key": "enabled",                "value": _get("grammar", "enabled", False)},
        {"type": "choice",  "label": "Backend",          "section": "grammar",       "key": "backend",                "value": _get("grammar", "backend", "apple_intelligence"),       "options": ["apple_intelligence", "ollama", "lm_studio"]},
        {"type": "header",  "label": "Text to Speech"},
        {"type": "bool",    "label": "Enabled",          "section": "tts",           "key": "enabled",                "value": _get("tts", "enabled", False)},
        {"type": "choice",  "label": "Voice model",      "section": "tts",           "key": "provider",               "value": _get("tts", "provider", "kokoro"),                      "options": ["kokoro", "phonon", "ming"]},
        {"type": "string",  "label": "Kokoro voice",     "section": "kokoro_tts",    "key": "voice",                  "value": _get("kokoro_tts", "voice", DEFAULT_TTS_VOICE),         "hint": "af_heart  af_bella  bf_emma  (wh whisper --voices)", "validate": _validate_tts_voice},
        {"type": "string",  "label": "Phonon voice",     "section": "phonon_tts",    "key": "voice",                  "value": _get("phonon_tts", "voice", "Easton"),                  "hint": "Easton  Zoey  Harper  Miles  (wh whisper --voices)", "validate": _validate_named_voice("phonon")},
        {"type": "choice",  "label": "Ming voice",       "section": "ming_tts",      "key": "voice",                  "value": _get("ming_tts", "voice", "US_Emma"),                   "options": ["US_Emma", "US_James", "US_Stella", "UK_Charlotte", "UK_George"]},
        {"type": "float",   "label": "Speed",            "section": "kokoro_tts",    "key": "speed",                  "value": _get("kokoro_tts", "speed", 1.0),                       "hint": f"{TTS_SPEED_MIN}-{TTS_SPEED_MAX}  1.0=normal", "validate": _validate_tts_speed},
        {"type": "string",  "label": "Shortcut",         "section": "tts",           "key": "speak_shortcut",         "value": _get("tts", "speak_shortcut", "alt+t"),                 "validate": _validate_shortcut_value},
        {"type": "header",  "label": "UI"},
        {"type": "bool",    "label": "Auto-paste",       "section": "ui",            "key": "auto_paste",             "value": _get("ui", "auto_paste", False)},
        {"type": "bool",    "label": "Overlay",          "section": "ui",            "key": "show_overlay",           "value": _get("ui", "show_overlay", True)},
        {"type": "bool",    "label": "Sounds",           "section": "ui",            "key": "sounds_enabled",         "value": _get("ui", "sounds_enabled", True)},
        {"type": "bool",    "label": "Notifications",    "section": "ui",            "key": "notifications_enabled",  "value": _get("ui", "notifications_enabled", False)},
        {"type": "header",  "label": "Service"},
        {"type": "int",     "label": "Idle unload",      "section": "service",       "key": "idle_unload_minutes",    "value": _get("service", "idle_unload_minutes", 20),             "hint": "min  0=never", "validate": _validate_range("Idle unload", 0)},
        {"type": "header",  "label": "Shortcuts"},
        {"type": "bool",    "label": "Enabled",          "section": "shortcuts",     "key": "enabled",                "value": _get("shortcuts", "enabled", True)},
        {"type": "string",  "label": "Proofread",        "section": "shortcuts",     "key": "proofread",              "value": _get("shortcuts", "proofread", "ctrl+shift+g"),         "validate": _validate_shortcut_value},
        {"type": "string",  "label": "Rewrite",          "section": "shortcuts",     "key": "rewrite",                "value": _get("shortcuts", "rewrite", "ctrl+shift+r"),           "validate": _validate_shortcut_value},
        {"type": "string",  "label": "Prompt engineer",  "section": "shortcuts",     "key": "prompt_engineer",        "value": _get("shortcuts", "prompt_engineer", "ctrl+shift+p"),   "validate": _validate_shortcut_value},
        {"type": "bool",    "label": "Paste result",     "section": "shortcuts",     "key": "paste_result",           "value": _get("shortcuts", "paste_result", True)},
        {"type": "header",  "label": "Replacements"},
        {"type": "bool",    "label": "Enabled",          "section": "replacements",  "key": "enabled",                "value": _get("replacements", "enabled", False)},
        {"type": "header",  "label": "Dictation"},
        {"type": "bool",    "label": "Commands",         "section": "dictation",     "key": "enabled",                "value": _get("dictation", "enabled", True)},
        {"type": "bool",    "label": "Strip fillers",    "section": "dictation",     "key": "strip_fillers",          "value": _get("dictation", "strip_fillers", True)},
        {"type": "header",  "label": "Audio"},
        {"type": "bool",    "label": "VAD",              "section": "audio",         "key": "vad_enabled",            "value": _get("audio", "vad_enabled", True)},
        {"type": "bool",    "label": "Noise reduction",  "section": "audio",         "key": "noise_reduction",        "value": _get("audio", "noise_reduction", True)},
        {"type": "bool",    "label": "Normalize",        "section": "audio",         "key": "normalize_audio",        "value": _get("audio", "normalize_audio", True)},
        {"type": "float",   "label": "Pre-buffer",       "section": "audio",         "key": "pre_buffer",             "value": _get("audio", "pre_buffer", 0.0),                       "hint": "sec  0=off", "validate": _validate_range("Pre-buffer", 0, 1)},
    ]

    _SHORTCUT_NAMES = {
        "speak_shortcut": "Read aloud",
        "proofread": "Proofread",
        "rewrite": "Rewrite",
        "prompt_engineer": "Prompt engineer",
    }

    selectable = [i for i, it in enumerate(ITEMS) if it["type"] != "header"]
    cursor  = [0]   # index into selectable
    vtop    = [0]   # first ITEMS index shown in viewport
    last_n  = [0]   # lines printed in last render
    extra   = [0]   # extra lines below block left by inline edit prompt
    VLINES  = 14    # content rows visible in viewport
    LW      = 18    # label column width

    BD = "\033[1m"
    DM = "\033[2m"
    GN = "\033[92m"
    CY = "\033[96m"
    YL = "\033[93m"
    RD = "\033[91m"
    RS = "\033[0m"
    HIDE = "\033[?25l"
    SHOW = "\033[?25h"

    stdin_fd = sys.stdin.fileno()
    old_tty  = termios.tcgetattr(stdin_fd)

    def _fmt(item):
        v, t = item["value"], item["type"]
        if t == "bool":
            return f"{GN}● on{RS}" if v else f"{DM}○ off{RS}"
        hint = item.get("hint", "")
        s = f"{CY}{v}{RS}"
        return f"{s}  {DM}{hint}{RS}" if hint else s

    def _adjust_vtop():
        sel_abs = selectable[cursor[0]]
        if sel_abs < vtop[0]:
            vtop[0] = sel_abs
        elif sel_abs >= vtop[0] + VLINES:
            vtop[0] = max(0, sel_abs - VLINES + 1)

    def _render(msg="", msg_color=DM):
        _adjust_vtop()
        lines = []
        lines.append(f"  {BD}Config{RS}  {DM}{config_path}{RS}")

        visible   = ITEMS[vtop[0]: vtop[0] + VLINES]
        has_above = vtop[0] > 0
        has_below = vtop[0] + VLINES < len(ITEMS)

        for row_i, item in enumerate(visible):
            abs_i = vtop[0] + row_i
            if item["type"] == "header":
                lines.append(f"  {DM}{item['label']}{RS}")
                continue
            is_sel = (abs_i == selectable[cursor[0]])
            val_s  = _fmt(item)
            if is_sel:
                lines.append(f"  {GN}▶{RS}  {BD}{item['label']:<{LW}}{RS}  {val_s}")
            else:
                lines.append(f"     {DM}{item['label']:<{LW}}{RS}  {val_s}")

        # Scroll indicator — doubles as status message when one is present
        if msg:
            lines.append(f"  {msg_color}{msg}{RS}")
        elif has_above and has_below:
            lines.append(f"  {DM}↑ above   ↓ below{RS}")
        elif has_above:
            lines.append(f"  {DM}↑ above{RS}")
        elif has_below:
            lines.append(f"  {DM}↓ below{RS}")
        else:
            lines.append("")

        lines.append(f"  {DM}↑↓ navigate   space toggle   enter edit   q quit{RS}")

        n_up = last_n[0] + extra[0]
        if n_up:
            sys.stdout.write(f"\033[{n_up}A")
        extra[0] = 0
        sys.stdout.write("".join(f"\r\033[2K{ln}\n" for ln in lines))
        sys.stdout.flush()
        last_n[0] = len(lines)

    def _read_key():
        b = os.read(stdin_fd, 1)
        if not b:
            # EOF (stdin closed / terminal disconnected) — treat as quit
            return "\x04"
        if b == b"\x1b":
            r, _, _ = _select.select([stdin_fd], [], [], 0.15)
            if r:
                # Arrow keys are 3-byte CSI sequences: ESC [ X
                # Read exactly 2 more bytes to avoid consuming the next keypress.
                rest = os.read(stdin_fd, 2)
                if rest == b"[A":
                    return "up"
                if rest == b"[B":
                    return "down"
                return ""   # unrecognised escape sequence — ignore
            return "esc"
        try:
            return b.decode("utf-8")
        except UnicodeDecodeError:
            return ""

    def _save(item) -> bool:
        try:
            from whisper_voice.config import _replace_in_section, _serialize_toml_value
            from whisper_voice.config.mutations import _locked_config_rewrite

            def transform(content: str) -> str:
                return _replace_in_section(
                    content, item["section"], item["key"],
                    _serialize_toml_value(item["value"])
                )

            return _locked_config_rewrite(transform)
        except Exception:
            return False

    def _reload_service() -> bool:
        """Hot-reload the running service so edits apply immediately."""
        try:
            from .client import send_service_request
            result = send_service_request({"action": "reload_config"}, timeout=5.0)
            return bool(result and result.get("success"))
        except Exception:
            return False

    def _saved_message(ok: bool) -> tuple:
        if not ok:
            return ("not saved", RD)
        if _reload_service():
            return ("saved · applied live", GN)
        return ("saved", GN)

    def _toggle() -> tuple:
        item = ITEMS[selectable[cursor[0]]]
        if item["type"] == "bool":
            item["value"] = not item["value"]
        elif item["type"] == "choice":
            opts = item["options"]
            idx = opts.index(item["value"]) if item["value"] in opts else -1
            item["value"] = opts[(idx + 1) % len(opts)]
        else:
            return ("", DM)
        return _saved_message(_save(item))

    def _edit() -> tuple:
        item = ITEMS[selectable[cursor[0]]]
        if item["type"] in ("bool", "choice"):
            return _toggle()

        prompt_text = f"  {item['label']} [{item['value']}]: "
        sys.stdout.write(f"{SHOW}\r\033[2K{BD}{prompt_text}{RS}")
        sys.stdout.flush()

        termios.tcsetattr(stdin_fd, termios.TCSADRAIN, old_tty)
        try:
            new_raw = input()
        except (EOFError, KeyboardInterrupt):
            new_raw = ""
        finally:
            tty.setraw(stdin_fd)
            sys.stdout.write(HIDE)

        # Compute how many terminal lines the prompt + typed input occupied
        # so _render can move the cursor back to the right position.
        try:
            # A terminal that reports no size (some pty wrappers) gives 0.
            cols = os.get_terminal_size(stdin_fd).columns or 80
        except OSError:
            cols = 80
        visible_len = len(prompt_text) + len(new_raw)
        extra[0] = max(1, (visible_len + cols - 1) // cols)

        v = new_raw.strip()
        if not v:
            return ("", DM)
        try:
            if item["type"] == "float":
                new_value = float(v)
            elif item["type"] == "int":
                new_value = int(v)
            else:
                new_value = v
        except ValueError:
            return ("invalid value", YL)
        validate = item.get("validate")
        if validate is not None:
            error = validate(new_value)
            if error:
                # The row keeps the value that is still in the config.
                return (str(error), YL)
        if item.get("key") in _SHORTCUT_NAMES:
            # The service ignores a combo that another action already uses,
            # so refuse it here instead of reporting it saved.
            from whisper_voice.shortcuts import normalize_shortcut

            wanted = normalize_shortcut(new_value)
            for other in ITEMS:
                if other is item or other.get("key") not in _SHORTCUT_NAMES:
                    continue
                if wanted and normalize_shortcut(str(other["value"])) == wanted:
                    return (f"{wanted} is already used by {_SHORTCUT_NAMES[other['key']]}.", YL)
            # Same spelling the menu app saves ("Shift+Control+R" -> "ctrl+shift+r").
            new_value = wanted
        item["value"] = new_value
        return _saved_message(_save(item))

    msg, msg_color = "", DM
    try:
        sys.stdout.write(HIDE)
        tty.setraw(stdin_fd)
        while True:
            _render(msg, msg_color)
            msg, msg_color = "", DM
            key = _read_key()
            if key in ("q", "Q", "\x03", "\x04", "esc"):
                break
            elif key == "up":
                cursor[0] = max(0, cursor[0] - 1)
            elif key == "down":
                cursor[0] = min(len(selectable) - 1, cursor[0] + 1)
            elif key == " ":
                msg, msg_color = _toggle()
            elif key in ("\r", "\n"):
                msg, msg_color = _edit()
    finally:
        termios.tcsetattr(stdin_fd, termios.TCSADRAIN, old_tty)
        sys.stdout.write(f"{SHOW}\n")
        sys.stdout.flush()


def _active_voice(data: dict) -> str:
    """"Model, voice" of the read-aloud voice in a config.toml dict."""
    provider = data.get("tts", {}).get("provider", "kokoro")
    defaults = {"kokoro": ("kokoro_tts", "af_heart"), "phonon": ("phonon_tts", "Easton"), "ming": ("ming_tts", "US_Emma")}
    section, default = defaults.get(provider, defaults["kokoro"])
    return f"{provider}, {data.get(section, {}).get('voice', default)}"


def cmd_config(args: list):
    """Show, edit, or print path to config."""
    config_path = _get_config_path()

    if not args or args[0] == "show":
        if not sys.stdin.isatty():
            # Non-interactive: print static summary
            if not config_path.exists():
                print(f"{C_YELLOW}Config not found: {config_path}{C_RESET}", file=sys.stderr)
                sys.exit(1)
            try:
                import tomllib
                with open(config_path, 'rb') as f:
                    data = tomllib.load(f)
            except Exception as e:
                print(f"{C_RED}Error reading config: {e}{C_RESET}", file=sys.stderr)
                return
            engine = data.get("transcription", {}).get("engine", "parakeet_v3")
            # Only WhisperKit has a language setting; MLX engines manage
            # language themselves.
            if engine == "whisperkit":
                language = data.get("whisper", {}).get("language", "auto")
                engine_label = f"{C_GREEN}{engine}{C_RESET}  {C_DIM}({language}){C_RESET}"
            elif engine == "qwen3_asr":
                model = data.get("qwen3_asr", {}).get(
                    "model", "mlx-community/Qwen3-ASR-1.7B-bf16"
                )
                engine_label = f"{C_GREEN}{engine}{C_RESET}  {C_DIM}({model}){C_RESET}"
            else:
                engine_label = f"{C_GREEN}{engine}{C_RESET}"
            def _on_off(v): return f"{C_GREEN}on{C_RESET}" if v else f"{C_DIM}off{C_RESET}"
            print()
            print(f"  {C_DIM}Engine{C_RESET}      {engine_label}")
            print(f"  {C_DIM}Grammar{C_RESET}     {_on_off(data.get('grammar',{}).get('enabled',False))}  {C_DIM}{data.get('grammar',{}).get('backend','')}{C_RESET}")
            print(f"  {C_DIM}TTS{C_RESET}         {_on_off(data.get('tts',{}).get('enabled',False))}  {C_DIM}{_active_voice(data)}{C_RESET}")
            idle = data.get("service", {}).get("idle_unload_minutes", 20)
            idle_label = "never" if idle == 0 else f"{idle}m"
            print(f"  {C_DIM}Idle unload{C_RESET} {C_GREEN}{idle_label}{C_RESET}")
            print(f"  {C_DIM}Hotkey{C_RESET}      {str(data.get('hotkey',{}).get('key','alt_r')).replace('_',' ')}")
            print()
            print(f"  {C_DIM}{config_path}{C_RESET}")
            print()
            return
        _interactive_config()
        return

    if args[0] == "edit":
        editor = os.environ.get("EDITOR", "").strip() or "open"
        if editor == "open":
            subprocess.run(["open", str(config_path)])
            return
        # $EDITOR often carries arguments ("code -w", "subl -w").
        import shlex

        try:
            command = shlex.split(editor)
        except ValueError:
            command = []
        if not command or shutil.which(command[0]) is None:
            print(
                f"{C_RED}$EDITOR is set to '{editor}', which is not a command on this Mac.{C_RESET}\n"
                f"{C_DIM}Open the file yourself: {config_path}{C_RESET}",
                file=sys.stderr,
            )
            sys.exit(1)
        os.execvp(command[0], [*command, str(config_path)])
        return

    if args[0] == "path":
        print(config_path)
        return

    print(f"{C_RED}Unknown config subcommand: {args[0]}{C_RESET}", file=sys.stderr)
    print(f"{C_DIM}Usage: wh config [show|edit|path]{C_RESET}", file=sys.stderr)
    sys.exit(1)
