# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Shareable `wh doctor --report` output.

Captures the information a developer typically asks for in a bug report:
service running state, engine, backend, macOS version, Python version,
installed packages, last N log lines. Paths and user directories are left
intact (they're already tied to the developer's own machine), but the
report never includes the actual content of the config file, recorded
audio, or transcription history.
"""

from __future__ import annotations

import re
import subprocess
import sys
from datetime import datetime
from pathlib import Path

from .constants import (
    C_BOLD,
    C_CYAN,
    C_DIM,
    C_GREEN,
    C_RESET,
    LOG_FILE,
    get_install_method,
)
from .lifecycle import (
    _get_config_path,
    _is_running,
    _read_config_backend_status,
    _read_config_engine,
)


def write_doctor_report(out_path: Path) -> None:
    sections = [
        _header(),
        _system_section(),
        _service_section(),
        _packages_section(),
        _log_tail_section(),
    ]
    body = "\n\n".join(s for s in sections if s)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(body + "\n", encoding="utf-8")
    print(f"  {C_GREEN}{C_BOLD}Report saved{C_RESET}  {C_DIM}→{C_RESET}  {C_CYAN}{out_path}{C_RESET}")


# ---------------------------------------------------------------------------
# Section builders
# ---------------------------------------------------------------------------

def _header() -> str:
    ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    try:
        from whisper_voice import __version__
    except Exception:
        __version__ = "unknown"
    return (
        f"# Local Whisper diagnostic report\n\n"
        f"- Generated: `{ts}`\n"
        f"- Version: `{__version__}`\n"
        f"- Install: `{get_install_method()}`"
    )


def _system_section() -> str:
    lines = ["## System", ""]
    lines.append(f"- Python: `{sys.version.split()[0]}`")
    macos = _run(["sw_vers", "-productVersion"])
    if macos:
        lines.append(f"- macOS: `{macos.strip()}`")
    arch = _run(["uname", "-m"])
    if arch:
        lines.append(f"- Architecture: `{arch.strip()}`")
    return "\n".join(lines)


def _service_section() -> str:
    running, pid = _is_running()
    backend = _read_config_backend_status() or "unknown"
    engine = _read_config_engine() or "unknown"
    config_path = _get_config_path()
    lines = ["## Service", ""]
    lines.append(f"- Running: `{'yes' if running else 'no'}`")
    if pid:
        lines.append(f"- PID: `{pid}`")
    lines.append(f"- Engine: `{engine}`")
    lines.append(f"- Grammar backend: `{backend}`")
    lines.append(f"- Config path: `{config_path}`")
    return "\n".join(lines)


def _packages_section() -> str:
    lines = ["## Python packages", ""]
    packages = [
        "sounddevice", "numpy", "pynput", "pyobjc-framework-AVFoundation",
        "mlx_audio", "requests", "soundfile", "misaki",
        "apple_fm_sdk",
    ]
    for pkg in packages:
        version = _pkg_version(pkg)
        mark = "x" if version else " "
        lines.append(f"- [{mark}] `{pkg}` {version or '(not installed)'}")
    return "\n".join(lines)


def _log_tail_section() -> str:
    if not LOG_FILE.exists():
        return "## Log tail\n\n_(no log file found)_"
    try:
        lines = LOG_FILE.read_text(encoding="utf-8", errors="replace").splitlines()
    except Exception as e:
        return f"## Log tail\n\n_(could not read log: {e})_"
    tail = _redact_log_lines([_ANSI_RE.sub("", line) for line in lines[-60:]])
    block = "\n".join(tail)
    return "## Log tail (last 60 lines, transcription snippets redacted)\n\n```\n" + block + "\n```"


# Prefixes in the service log that carry transcription text we don't want to
# leak in a shareable report. Any line containing one of these markers has
# everything from the marker onward replaced with ``<redacted>``.
_REDACT_MARKERS = (
    "Raw:", "Copied:", "Pasted:", "Retry:",
    "Segment:", "Fixed:", "TTS: speaking",
    "Stripped hallucination", "Rejected as hallucination",
    "Long session chunk", "Recovery: restored",
)


# The service log is colored for `wh log`; a pasted report must be plain text.
_ANSI_RE = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")


def _redact_log_line(line: str) -> str:
    for marker in _REDACT_MARKERS:
        idx = line.find(marker)
        if idx != -1:
            return line[: idx + len(marker)] + " <redacted>"
    return line


# A service log entry: two spaces, the time, two spaces, a status symbol.
# ("  17:34:01  ✓  ..."). Strict on purpose: a dictated line that merely
# starts with a time must not pass for an entry.
_LOG_ENTRY_RE = re.compile(r"^  \d{2}:\d{2}:\d{2}  \S+  ")
_TRACEBACK_START = "Traceback (most recent call last):"
_TRACEBACK_FRAME_RE = re.compile(r'^\s+File ".*", line \d+')
# The last line of a traceback names an exception class. Anything else in
# that place is not kept, so a dictated "Note: ..." cannot pass for one.
_EXCEPTION_NAME_RE = re.compile(
    r"^[A-Za-z_][\w.]*(?:Error|Exception|Warning|Interrupt|Exit|Iteration|Timeout|Failure)$"
)


def _redact_log_lines(lines: list[str]) -> list[str]:
    """Redact transcript text, including the lines a multi-line one ran onto.

    Logs written before entries were kept to one line continue a dictation
    with line breaks on lines that have no time and no marker. Those lines
    are dropped until the next entry starts. The tail may also begin in the
    middle of such an entry, so unmarked lines before the first entry go too.

    A Python traceback is kept even there, since a crash right after a
    dictation is what the report is for. Inside a transcript only lines with
    the exact shape of a traceback survive: each ``File "...", line N`` frame,
    the one source line under it, and the exception's name. Its message is
    redacted because it can quote the text being processed, and anything
    else is dropped.
    """
    out: list[str] = []
    in_transcript = True
    in_traceback = False
    after_frame = False
    saw_frame = False
    for line in lines:
        if _LOG_ENTRY_RE.match(line):
            redacted = _redact_log_line(line)
            in_transcript = redacted != line
            in_traceback = False
            out.append(redacted)
        elif line.rstrip() == _TRACEBACK_START:
            in_traceback = True
            after_frame = False
            saw_frame = False
            out.append(line)
        elif in_traceback and not in_transcript:
            # Not transcript territory: keep the traceback as it is.
            out.append(line)
            if line[:1] not in (" ", "\t"):
                in_traceback = False
        elif in_traceback:
            if _TRACEBACK_FRAME_RE.match(line):
                out.append(line)
                after_frame = True
                saw_frame = True
            elif after_frame and line[:1] in (" ", "\t"):
                out.append(line)  # the source line under a frame
                after_frame = False
            else:
                after_frame = False
                if line[:1] not in (" ", "\t"):
                    in_traceback = False
                    name, colon, _message = line.partition(":")
                    if saw_frame and _EXCEPTION_NAME_RE.match(name.strip()):
                        out.append(f"{name}: <redacted>" if colon else name)
        elif not in_transcript:
            out.append(line)
    return out


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _run(cmd: list[str]) -> str:
    try:
        result = subprocess.run(cmd, capture_output=True, text=True, timeout=2)
        return result.stdout
    except Exception:
        return ""


def _pkg_version(name: str) -> str:
    """Return the installed package version, or "" if not installed.

    Tries the PyPI distribution name (underscores → dashes) first, then the
    literal module name, so packages like ``apple_fm_sdk`` are resolved
    regardless of which spelling the installer recorded.
    """
    from importlib.metadata import version as _version

    for candidate in (name.replace("_", "-"), name):
        try:
            return _version(candidate)
        except Exception:
            continue
    return ""
