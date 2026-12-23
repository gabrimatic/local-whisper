# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Command socket client for wh whisper / listen / transcribe."""

import os
import signal
import sys
from pathlib import Path

from .constants import C_BOLD, C_CYAN, C_DIM, C_RED, C_RESET, CMD_SOCKET_PATH
from .lifecycle import _is_running

# The command server reads at most this many bytes per request.
_MAX_REQUEST_BYTES = 65536

_WHISPER_USAGE = 'wh whisper "text" [--voice NAME] [--speed N] [--output FILE|-]   or   wh whisper --voices'


def _print_error(message: str) -> None:
    """One line on stderr, in red only when stderr is a terminal."""
    if sys.stderr.isatty():
        print(f"{C_RED}{message}{C_RESET}", file=sys.stderr)
    else:
        print(message, file=sys.stderr)


def _fail(message: str, code: int = 1):
    _print_error(message)
    sys.exit(code)


def _cmd_connect():
    """Connect to the command socket. Raises on failure."""
    import socket as _socket
    sock = _socket.socket(_socket.AF_UNIX, _socket.SOCK_STREAM)
    sock.connect(CMD_SOCKET_PATH)
    return sock


def send_service_request(request: dict, timeout: float = 10.0):
    """Best-effort request to the running service.

    Returns the final response dict, or None when the service is not
    running / not reachable. Never exits the process — callers use this
    for optional niceties like hot-reloading config after a CLI write.
    """
    import json

    running, _ = _is_running()
    if not running:
        return None
    try:
        sock = _cmd_connect()
    except Exception:
        return None
    try:
        sock.sendall((json.dumps(request) + "\n").encode())
        sock.settimeout(timeout)
        buf = b""
        while True:
            chunk = sock.recv(4096)
            if not chunk:
                return None
            buf += chunk
            while b"\n" in buf:
                line, buf = buf.split(b"\n", 1)
                line = line.strip()
                if not line:
                    continue
                try:
                    msg = json.loads(line.decode("utf-8"))
                except Exception:
                    continue
                if msg.get("type") in ("done", "error"):
                    return msg
    except Exception:
        return None
    finally:
        try:
            sock.close()
        except Exception:
            pass


def _cmd_send_recv(request: dict, on_message=None) -> dict:
    """Send a command and wait for the final response.

    Returns the final ``done`` or ``error`` message, with ``_interrupted``
    set when Ctrl+C asked the service to stop. ``on_message`` receives every
    other message (``started``, ``audio``). Exits with one line on stderr
    when the service cannot be reached.
    """
    import json

    running, _ = _is_running()
    if not running:
        _fail("Service not running. Start with: wh start")

    try:
        sock = _cmd_connect()
    except (FileNotFoundError, ConnectionRefusedError):
        _fail("Cannot connect to service. Try: wh restart")
    except OSError as e:
        _fail(f"Cannot connect to service ({e.strerror or e}). Try: wh restart")

    # Handle Ctrl+C: send stop and exit cleanly
    stop_sent = False

    def _on_interrupt(*_):
        nonlocal stop_sent
        if not stop_sent:
            stop_sent = True
            try:
                sock.sendall((json.dumps({"action": "stop"}) + "\n").encode())
            except Exception:
                pass

    original_sigint = signal.getsignal(signal.SIGINT)
    signal.signal(signal.SIGINT, _on_interrupt)

    def _final(msg: dict) -> dict:
        msg["_interrupted"] = stop_sent
        return msg

    try:
        data = (json.dumps(request) + "\n").encode()
        sock.sendall(data)

        # 2h cap guards against a catatonic service while still allowing
        # long Qwen3-ASR runs (docs: up to 20 min native). Ctrl+C remains
        # the primary escape — the signal handler sends `stop` and the
        # service responds, unblocking recv().
        sock.settimeout(2 * 60 * 60)
        buf = bytearray()
        last_response = None
        while True:
            chunk = sock.recv(1 << 16)
            if not chunk:
                break
            # Search only the new bytes: audio frames are long lines.
            search_from = len(buf)
            buf += chunk
            while True:
                newline = buf.find(b"\n", search_from)
                if newline < 0:
                    break
                line = bytes(buf[:newline]).strip()
                del buf[:newline + 1]
                search_from = 0
                if not line:
                    continue
                try:
                    msg = json.loads(line.decode("utf-8"))
                except Exception:
                    continue
                last_response = msg
                msg_type = msg.get("type")
                if msg_type in ("done", "error"):
                    return _final(msg)
                if msg_type == "started" and msg.get("action") == "listen":
                    print("Recording... (Ctrl+C to stop)", file=sys.stderr)
                if on_message is not None:
                    on_message(msg)

        if last_response is not None and last_response.get("type") in ("done", "error"):
            return _final(last_response)
        return _final({"type": "error", "message": "The service closed the connection before answering. See: wh log"})
    except OSError as e:
        return _final({"type": "error", "message": f"Lost the connection to the service ({e.strerror or e}). See: wh log"})
    finally:
        signal.signal(signal.SIGINT, original_sigint)
        try:
            sock.close()
        except Exception:
            pass


def _whisper_options(args: list) -> dict:
    """Parse wh whisper arguments. Exits with one line on stderr when they are wrong."""
    opts = {"voice": None, "speed": None, "output": None, "voices": False}
    text_parts = []
    i = 0
    only_text = False
    while i < len(args):
        arg = args[i]
        i += 1
        if only_text:
            text_parts.append(arg)
            continue
        if arg == "--":
            only_text = True
            continue
        if arg in ("-h", "--help"):
            print(f"Usage: {_WHISPER_USAGE}")
            sys.exit(0)
        if arg == "--voices":
            opts["voices"] = True
            continue
        name, has_value, value = arg.partition("=")
        if name in ("--voice", "--speed", "--output"):
            if not has_value:
                if i >= len(args):
                    _fail(f"{name} needs a value. Usage: {_WHISPER_USAGE}")
                value = args[i]
                i += 1
            opts[name[2:]] = value
            continue
        if arg.startswith("--"):
            _fail(f"Unknown option {arg}. Usage: {_WHISPER_USAGE} (text that starts with -- goes after --)")
        text_parts.append(arg)
    opts["text"] = " ".join(text_parts)
    return opts


def _list_voices() -> None:
    """Print the voices of the active voice model, one per line, name first."""
    from whisper_voice.config import DEFAULT_TTS_VOICE, get_config
    from whisper_voice.tts.voices import RECOMMENDED_VOICES, VoiceError, active_voices

    config = get_config()
    try:
        model_name, voices, in_use = active_voices(config)
    except VoiceError as e:
        _fail(str(e))
    kokoro = config.tts.provider == "kokoro"
    color = sys.stdout.isatty()
    if color:
        print(f"  {C_BOLD}{model_name} voices{C_RESET}{C_DIM}  (change the voice model with: wh config){C_RESET}")
    width = max(len(v) for v, _ in voices)
    for name, label in voices:
        notes = []
        if kokoro and name == DEFAULT_TTS_VOICE:
            notes.append("default")
        if kokoro and name in RECOMMENDED_VOICES:
            notes.append("most natural")
        if name == in_use:
            notes.append("in use")
        note = f"  ({', '.join(notes)})" if notes else ""
        if color:
            print(f"  {C_CYAN}{name:<{width}}{C_RESET}  {label}{C_DIM}{note}{C_RESET}")
        else:
            print(f"{name:<{width}}  {label}{note}")


def _check_output_target(output: str) -> None:
    """Fail before any synthesis when the WAV cannot be written."""
    if output == "-":
        if sys.stdout.isatty():
            _fail("Refusing to write audio to the terminal. Redirect stdout, or use --output FILE.")
        return
    path = Path(output).expanduser()
    if path.is_dir():
        _fail(f"{output} is a folder. Give a file name, for example {path / 'speech.wav'}")
    parent = path.parent
    if not parent.is_dir():
        _fail(f"Cannot write {output}: the folder {parent} does not exist.")
    if not os.access(parent, os.W_OK):
        _fail(f"Cannot write {output}: no permission to write in {parent}.")


def _write_output(output: str, wav: bytes) -> None:
    """Write the WAV to stdout or atomically to a file."""
    if output == "-":
        try:
            sys.stdout.buffer.write(wav)
            sys.stdout.buffer.flush()
        except BrokenPipeError:
            # Point stdout at /dev/null so the interpreter's exit flush stays quiet.
            devnull = os.open(os.devnull, os.O_WRONLY)
            os.dup2(devnull, sys.stdout.fileno())
            _fail("The program reading the audio closed its input before the audio was written.")
        return

    import tempfile

    path = Path(output).expanduser()
    try:
        fd, tmp_name = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
    except OSError as e:
        _fail(f"Cannot write {output}: {e.strerror or e}")
    try:
        umask = os.umask(0)
        os.umask(umask)
        os.fchmod(fd, 0o666 & ~umask)
        with os.fdopen(fd, "wb") as f:
            f.write(wav)
        os.replace(tmp_name, path)
    except OSError as e:
        _fail(f"Cannot write {output}: {e.strerror or e}")
    finally:
        try:
            os.unlink(tmp_name)
        except FileNotFoundError:
            pass
        except OSError:
            pass


def _require_service_features(*features: str) -> None:
    """Fail when the running service predates an option, instead of ignoring it.

    An older service would play the audio aloud and drop --output or --speed.
    When the service cannot be reached, _cmd_send_recv reports why.
    """
    reply = send_service_request({"action": "capabilities"}, timeout=5.0)
    if reply is None:
        return
    message = reply.get("message") or ""
    if reply.get("type") == "error" and not message.startswith("Unknown command"):
        _fail(message or "The service refused the request.")
    missing = [f for f in features if f not in (reply.get("features") or [])]
    if missing:
        _fail("The running service is older than this wh and cannot do that. Restart it with: wh restart")


def cmd_whisper(args: list):
    """Speak text aloud via TTS, or write it as a WAV file."""
    import base64
    import json

    opts = _whisper_options(args)
    if opts["voices"]:
        _list_voices()
        return

    text = opts["text"]
    # Read from stdin if no text provided and stdin is piped
    if not text and not sys.stdin.isatty():
        try:
            text = sys.stdin.read()
        except (OSError, UnicodeDecodeError) as e:
            _fail(f"Cannot read text from stdin: {e}")
    text = text.strip()
    if not text:
        _fail(f"No text provided. Usage: {_WHISPER_USAGE}")

    request = {"action": "whisper", "text": text}
    if opts["voice"] is not None:
        voice = opts["voice"].strip()
        if not voice:
            _fail("--voice needs a voice name. List them with: wh whisper --voices")
        request["voice"] = voice
    if opts["speed"] is not None:
        from whisper_voice.config import parse_tts_speed

        try:
            request["speed"] = parse_tts_speed(opts["speed"].strip())
        except ValueError as e:
            _fail(str(e))
    output = opts["output"]
    if output is not None:
        if not output.strip():
            _fail("--output needs a file path, or - for stdout.")
        _check_output_target(output)
        request["output"] = "wav"

    if len(json.dumps(request).encode()) + 1 > _MAX_REQUEST_BYTES:
        _fail(f"The text is too long for one request ({len(text)} characters, 64 KB at most). Split it into parts.")

    needed = []
    if output is not None:
        needed.append("whisper_output")
    if "speed" in request:
        needed.append("whisper_speed")
    if needed:
        _require_service_features(*needed)

    audio = bytearray()

    def _on_message(msg: dict) -> None:
        if msg.get("type") == "audio":
            try:
                audio.extend(base64.b64decode(msg.get("data", ""), validate=True))
            except (ValueError, TypeError):
                _fail("The service sent damaged audio. See: wh log")

    result = _cmd_send_recv(request, on_message=_on_message if output is not None else None)
    if result.get("_interrupted"):
        _fail("Stopped.", 130)
    if result.get("type") == "error":
        _fail(result.get("message") or "Text-to-speech failed. See: wh log")
    if output is None:
        return

    expected = result.get("bytes")
    if not audio or (isinstance(expected, int) and expected != len(audio)):
        _fail(f"The service sent incomplete audio ({len(audio)} of {expected} bytes). Try again, or see: wh log")
    _write_output(output, bytes(audio))


def cmd_listen(args: list):
    """Record from microphone and output transcription."""
    max_duration = 0
    raw = False
    for arg in args:
        if arg == "--raw":
            raw = True
        else:
            try:
                max_duration = int(arg)
                if max_duration < 0:
                    raise ValueError(arg)
            except ValueError:
                print(f"{C_RED}Invalid argument: {arg}{C_RESET}", file=sys.stderr)
                print(f"{C_DIM}Usage: wh listen [seconds] [--raw]{C_RESET}", file=sys.stderr)
                sys.exit(1)

    request = {"action": "listen", "max_duration": max_duration, "raw": raw}
    result = _cmd_send_recv(request)

    if result.get("type") == "error":
        _fail(result.get("message") or "Unknown error")
    elif result.get("type") == "done":
        text = result.get("text", "")
        if text:
            print(text)


def cmd_transcribe(args: list):
    """Transcribe an audio file."""
    raw = False
    file_path = None
    for arg in args:
        if arg == "--raw":
            raw = True
        elif arg.startswith("--") and not Path(arg).exists():
            print(f"{C_RED}Unknown option {arg}. Usage: wh transcribe <file> [--raw]{C_RESET}", file=sys.stderr)
            sys.exit(1)
        elif file_path is None:
            file_path = arg
        else:
            print(f"{C_RED}Unexpected argument: {arg}{C_RESET}", file=sys.stderr)
            sys.exit(1)

    if not file_path:
        print(f"{C_RED}No file provided.{C_RESET}", file=sys.stderr)
        print(f"{C_DIM}Usage: wh transcribe <file> [--raw]{C_RESET}", file=sys.stderr)
        sys.exit(1)

    # Resolve to absolute path
    file_path = str(Path(file_path).resolve())

    request = {"action": "transcribe", "path": file_path, "raw": raw}
    result = _cmd_send_recv(request)

    if result.get("type") == "error":
        _fail(result.get("message") or "Unknown error")
    elif result.get("type") == "done":
        text = result.get("text", "")
        if text:
            print(text)
