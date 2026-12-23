# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""`lw remote`: set up a transcription model hosted on another machine or service."""

import sys

from .constants import C_BOLD, C_CYAN, C_DIM, C_GREEN, C_RED, C_RESET, C_YELLOW

# Ready-made addresses for common services. Model names are suggestions; any
# model the server offers can be set with `lw remote model`.
PRESETS: dict[str, dict[str, str]] = {
    "openai": {
        "name": "OpenAI",
        "base_url": "https://api.openai.com/v1",
        "model": "gpt-transcribe",
    },
    "groq": {
        "name": "Groq",
        "base_url": "https://api.groq.com/openai/v1",
        "model": "whisper-large-v3-turbo",
    },
    "mistral": {
        "name": "Mistral",
        "base_url": "https://api.mistral.ai/v1",
        "model": "voxtral-mini-transcribe-3",
    },
}

_USAGE = f"""  {C_BOLD}lw remote{C_RESET}                       Show the remote server settings
  {C_BOLD}lw remote set <url> <model>{C_RESET}     Set the server address and model
  {C_BOLD}lw remote preset <name>{C_RESET}         Use a ready-made address ({", ".join(PRESETS)})
  {C_BOLD}lw remote url <url>{C_RESET}             Change only the address
  {C_BOLD}lw remote model <name>{C_RESET}          Change only the model
  {C_BOLD}lw remote language <code|auto>{C_RESET}  Set the spoken language
  {C_BOLD}lw remote key{C_RESET}                   Save the API key in the Keychain (asks, hidden)
  {C_BOLD}lw remote key --clear{C_RESET}           Remove the saved key
  {C_BOLD}lw remote test{C_RESET}                  Check the connection and list models
  {C_BOLD}lw remote use{C_RESET}                   Switch dictation to the remote server"""


def _fail(message: str) -> None:
    print(f"{C_RED}{message}{C_RESET}", file=sys.stderr)
    sys.exit(1)


def _update(key: str, value) -> None:
    from whisper_voice.config import update_config_field

    if not update_config_field("remote", key, value):
        _fail("Could not save. Fix ~/.whisper/config.toml and try again.")


def _notify() -> None:
    from .settings import _notify_service_reload

    _notify_service_reload()


def _active_engine() -> str:
    from whisper_voice.config import get_config

    return get_config().transcription.engine


def _show() -> None:
    from whisper_voice.config import get_config
    from whisper_voice.engines.remote_support import api_key_for, try_resolve_endpoint

    cfg = get_config().remote
    active = _active_engine() == "remote"
    print()
    if not cfg.base_url:
        print(f"  {C_DIM}No remote server is set up.{C_RESET}")
        print()
        print(_USAGE)
        print()
        return
    endpoint, error = try_resolve_endpoint(cfg.base_url)
    print(f"  Server:    {C_CYAN}{cfg.base_url}{C_RESET}")
    if endpoint is None:
        print(f"  {C_RED}{error}{C_RESET}")
    else:
        where = endpoint.location_label
        tone = C_YELLOW if endpoint.is_off_device else C_GREEN
        print(f"  Location:  {tone}{where}{C_RESET}  {C_DIM}{endpoint.host}{C_RESET}")
        key, source = api_key_for(endpoint)
        if key:
            origin = "Keychain" if source == "keychain" else "environment variable"
            print(f"  API key:   {C_GREEN}saved{C_RESET}  {C_DIM}{origin}{C_RESET}")
        else:
            print(f"  API key:   {C_DIM}none{C_RESET}")
    print(f"  Model:     {C_CYAN}{cfg.model or '(not set)'}{C_RESET}")
    print(f"  Language:  {cfg.language}")
    state = f"{C_GREEN}in use{C_RESET}" if active else f"{C_DIM}not in use (lw remote use){C_RESET}"
    print(f"  Dictation: {state}")
    if endpoint is not None and endpoint.is_off_device:
        print()
        print(f"  {C_DIM}While this engine is in use, each recording is sent to {endpoint.host}.{C_RESET}")
    print()


def _set_url(url: str) -> None:
    from whisper_voice.engines.remote_support import RemoteConfigError, resolve_endpoint

    try:
        endpoint = resolve_endpoint(url)
    except RemoteConfigError as exc:
        _fail(str(exc))
    _update("base_url", url.strip())
    _update("provider", "custom")
    print(f"{C_GREEN}Server set:{C_RESET} {endpoint.base_url}  {C_DIM}({endpoint.location_label}){C_RESET}")


def _set_model(model: str) -> None:
    model = model.strip()
    if not model or len(model) > 200 or any(ord(ch) < 32 for ch in model):
        _fail("That model name is not valid.")
    _update("model", model)
    print(f"{C_GREEN}Model set:{C_RESET} {model}")


def _set_key(args: list) -> None:
    from whisper_voice.config import get_config
    from whisper_voice.engines.remote_support import (
        RemoteConfigError,
        keychain_delete,
        keychain_set,
        resolve_endpoint,
    )

    try:
        endpoint = resolve_endpoint(get_config().remote.base_url)
    except RemoteConfigError as exc:
        _fail(f"Set the server address first. {exc}")

    if args and args[0] == "--clear":
        if keychain_delete(endpoint.account):
            print(f"{C_GREEN}Key removed for {endpoint.host}.{C_RESET}")
        else:
            print(f"{C_DIM}No key was saved for {endpoint.host}.{C_RESET}")
        return
    if args:
        # A key on the command line lands in shell history and the process
        # list. Refuse it outright.
        _fail("Do not pass the key as an argument. Run `lw remote key` and paste it when asked.")

    if sys.stdin.isatty():
        import getpass

        try:
            key = getpass.getpass(f"  API key for {endpoint.host} (hidden): ")
        except (KeyboardInterrupt, EOFError):
            print()
            sys.exit(1)
    else:
        key = sys.stdin.readline()
    try:
        keychain_set(endpoint.account, key)
    except RemoteConfigError as exc:
        _fail(str(exc))
    print(f"{C_GREEN}Key saved in the Keychain for {endpoint.host}.{C_RESET}")


def _test() -> bool:
    from whisper_voice.engines.remote import RemoteEngine

    engine = RemoteEngine()
    try:
        result = engine.probe()
    finally:
        engine.close()
    if result.ok:
        print(f"{C_GREEN}✓{C_RESET} {result.message}")
    else:
        print(f"{C_RED}✗{C_RESET} {result.message}", file=sys.stderr)
    if result.models:
        shown = result.models[:40]
        print(f"  {C_DIM}Models on this server:{C_RESET}")
        for model in shown:
            print(f"    {model}")
        if len(result.models) > len(shown):
            print(f"    {C_DIM}… and {len(result.models) - len(shown)} more{C_RESET}")
    return result.ok


def cmd_remote(args: list) -> None:
    """Show or change the remote transcription server."""
    if not args:
        _show()
        return

    sub, rest = args[0], args[1:]

    if sub in ("-h", "--help", "help"):
        print()
        print(_USAGE)
        print()
    elif sub == "set":
        if len(rest) != 2:
            _fail("Usage: lw remote set <url> <model>")
        _set_url(rest[0])
        _set_model(rest[1])
        _notify()
    elif sub == "preset":
        if len(rest) != 1 or rest[0].lower() not in PRESETS:
            _fail(f"Usage: lw remote preset <{'|'.join(PRESETS)}>")
        preset = PRESETS[rest[0].lower()]
        _set_url(preset["base_url"])
        _update("provider", rest[0].lower())
        _set_model(preset["model"])
        _notify()
        print(f"{C_DIM}Next: lw remote key, then lw remote test{C_RESET}")
    elif sub == "url":
        if len(rest) != 1:
            _fail("Usage: lw remote url <url>")
        if _active_engine() == "remote" and not rest[0].strip():
            _fail("Switch to another engine before clearing the server address.")
        _set_url(rest[0])
        _notify()
    elif sub == "model":
        if len(rest) != 1:
            _fail("Usage: lw remote model <name>")
        _set_model(rest[0])
        _notify()
    elif sub == "language":
        if len(rest) != 1:
            _fail("Usage: lw remote language <code|auto>")
        value = rest[0].strip().lower() or "auto"
        if len(value) > 12 or not all(ch.isalnum() or ch in "-_" for ch in value):
            _fail("Use a language code such as en, de or fa, or auto.")
        _update("language", value)
        print(f"{C_GREEN}Language set:{C_RESET} {value}")
        _notify()
    elif sub == "key":
        _set_key(rest)
        _notify()
    elif sub == "test":
        if not _test():
            sys.exit(1)
    elif sub == "use":
        from .settings import cmd_engine

        cmd_engine(["remote"])
    else:
        print(f"{C_RED}Unknown: lw remote {sub}{C_RESET}", file=sys.stderr)
        print(_USAGE, file=sys.stderr)
        sys.exit(1)
