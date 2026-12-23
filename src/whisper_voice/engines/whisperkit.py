# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
WhisperKit transcription engine for Local Whisper.

Handles speech-to-text transcription via local WhisperKit server.
"""

import atexit
import subprocess
import time
from pathlib import Path
from urllib.parse import urlparse

import requests

from ..config import get_config
from ..utils import TRANSCRIBE_CHECK_TIMEOUT, log
from .base import TranscriptionEngine
from .model_store import MODEL_DIR
from .status import engine_model_load_path
from .whisperkit_runtime import require_whisperkit_cli

# Startup timeout for WhisperKit server. The first load of a model compiles it
# for this Mac, which can take minutes for the large variants.
STARTUP_TIMEOUT = 300
# Read timeout when the config asks for "no limit". The pipeline watchdog is
# the real ceiling; this only stops a dead socket from hanging forever.
UNLIMITED_READ_TIMEOUT = 900
SERVER_LOG = Path.home() / ".whisper" / "whisperkit.log"
_LOCAL_ONLY = (
    "WhisperKit runs on this Mac only. To use a server on another machine, "
    "pick the Remote server engine."
)


class WhisperKitEngine(TranscriptionEngine):
    """WhisperKit client for speech-to-text transcription."""

    def __init__(self):
        self._session = requests.Session()
        self._process = None
        self._log_handle = None
        self._last_request_time: float = 0
        self.last_error = ""
        self.reused_running_server = False
        atexit.register(self.close)

    @property
    def name(self) -> str:
        return "WhisperKit"

    def _is_local_url(self, url: str) -> bool:
        host = urlparse(url).hostname
        return host in ("localhost", "127.0.0.1", "::1")

    def _ensure_fresh_session(self) -> None:
        """Refresh session if idle too long to prevent connection staleness."""
        idle_time = time.time() - self._last_request_time
        if self._last_request_time > 0 and idle_time > 300:  # 5 minutes
            log(f"Session idle {idle_time:.0f}s, refreshing")
            self._session.close()
            self._session = requests.Session()

    def running(self) -> bool:
        """Check if WhisperKit server is running."""
        config = get_config()
        if not self._is_local_url(config.whisper.check_url):
            return False
        try:
            r = self._session.get(
                config.whisper.check_url,
                timeout=TRANSCRIBE_CHECK_TIMEOUT,
                allow_redirects=False,
            )
            return r.status_code == 200
        except (requests.RequestException, ConnectionError):
            return False

    def _fail(self, message: str) -> bool:
        self.last_error = message
        log(message, "ERR")
        return False

    def _log_tail(self) -> str:
        try:
            lines = [ln.strip() for ln in SERVER_LOG.read_text(errors="replace").splitlines() if ln.strip()]
        except OSError:
            return ""
        return lines[-1][:200] if lines else ""

    def start(self) -> bool:
        """Start WhisperKit server if not running."""
        config = get_config()

        if not self._is_local_url(config.whisper.check_url) or not self._is_local_url(config.whisper.url):
            return self._fail(_LOCAL_ONLY)

        if self.running():
            self.last_error = ""
            # Not started by this service: it serves whatever model it was
            # launched with, which may differ from the one in Settings.
            self.reused_running_server = True
            log("Using the WhisperKit server that is already running on this port", "OK")
            return True
        self.reused_running_server = False

        try:
            cli_path = require_whisperkit_cli()
        except RuntimeError as exc:
            return self._fail(str(exc))

        model_path = engine_model_load_path("whisperkit")
        if model_path is None:
            return self._fail("The WhisperKit model is not on this Mac yet.")

        # The server must listen where the configured URL points.
        parsed = urlparse(config.whisper.url)
        port = parsed.port or 50060
        command = [
            cli_path, "serve",
            "--model-path", str(model_path),
            "--host", parsed.hostname or "localhost",
            "--port", str(port),
            "--download-tokenizer-path", str(MODEL_DIR / "whisperkit-tokenizers"),
        ]

        log(f"Starting WhisperKit server ({model_path.name}, port {port})...")
        try:
            SERVER_LOG.parent.mkdir(parents=True, exist_ok=True)
            self._log_handle = open(SERVER_LOG, "w", encoding="utf-8")  # noqa: SIM115
            self._process = subprocess.Popen(
                command,
                stdout=subprocess.DEVNULL,
                stderr=self._log_handle,
                start_new_session=True,
            )
        except FileNotFoundError:
            return self._fail("The WhisperKit CLI could not be started. Run: lw doctor --fix")
        except OSError as exc:
            return self._fail(f"The WhisperKit server could not be started: {exc}")

        for i in range(STARTUP_TIMEOUT):
            time.sleep(1)
            # Fail fast if the subprocess exited during startup.
            if self._process.poll() is not None:
                rc = self._process.returncode
                self._process = None
                tail = self._log_tail()
                return self._fail(
                    f"The WhisperKit server stopped while starting (code {rc})."
                    + (f" {tail}" if tail else "")
                )
            if self.running():
                self.last_error = ""
                log("Whisper server ready", "OK")
                return True
            if i % 10 == 9:
                log(f"Loading Whisper model... ({i+1}s)")

        self.close()
        return self._fail(f"The WhisperKit server did not come up within {STARTUP_TIMEOUT} seconds.")

    def transcribe(self, path: Path) -> tuple[str | None, str | None]:
        """
        Transcribe audio file.

        Returns: (text, error) tuple. On success, error is None.
        """
        config = get_config()

        if not self._is_local_url(config.whisper.url):
            return None, _LOCAL_ONLY

        if not path or not path.exists():
            return None, "No audio"

        try:
            with open(path, 'rb') as f:
                data = {'model': config.whisper.model}
                if config.whisper.language and config.whisper.language != "auto":
                    data['language'] = config.whisper.language

                # Use prompt from config (settings writes resolved text on save)
                preset = config.whisper.prompt_preset
                if preset != "none":
                    resolved_prompt = config.whisper.prompt
                    if resolved_prompt and resolved_prompt.strip():
                        data['prompt'] = resolved_prompt

                # Temperature for decoding
                data['temperature'] = str(config.whisper.temperature)

                # Request verbose JSON for segment-level filtering
                data['response_format'] = 'verbose_json'

                # timeout=0 means unlimited read, but keep reasonable connect timeout
                if config.whisper.timeout > 0:
                    timeout = (10, config.whisper.timeout)
                else:
                    timeout = (10, UNLIMITED_READ_TIMEOUT)

                # Retry with session refresh on connection errors
                for attempt in range(2):
                    try:
                        self._ensure_fresh_session()
                        r = self._session.post(
                            config.whisper.url,
                            files={'file': (path.name, f, 'audio/wav')},
                            data=data,
                            timeout=timeout,
                            allow_redirects=False,
                        )
                        self._last_request_time = time.time()
                        r.raise_for_status()

                        try:
                            body = r.json()
                        except Exception:
                            body = {}

                        # Try verbose_json segment filtering first
                        # Client-side filtering is a light safety net only - server-side
                        # thresholds already do strict filtering. Use lenient thresholds
                        # and AND logic so both must fail to drop a segment.
                        CLIENT_NO_SPEECH_THRESHOLD = 0.9
                        CLIENT_COMPRESSION_RATIO_THRESHOLD = 3.5
                        segments = body.get('segments')
                        if segments is not None:
                            kept = []
                            for seg in segments:
                                no_speech_prob = seg.get('no_speech_prob', 0.0)
                                compression_ratio = seg.get('compression_ratio', 1.0)
                                log(
                                    f"Segment: no_speech_prob={no_speech_prob:.2f}, "
                                    f"compression_ratio={compression_ratio:.2f}, "
                                    f"text={seg.get('text', '').strip()[:40]!r}"
                                )
                                if (no_speech_prob > CLIENT_NO_SPEECH_THRESHOLD
                                        and compression_ratio > CLIENT_COMPRESSION_RATIO_THRESHOLD):
                                    log(
                                        f"Dropping segment (no_speech_prob={no_speech_prob:.2f}, "
                                        f"compression_ratio={compression_ratio:.2f})"
                                    )
                                    continue
                                seg_text = seg.get('text', '').strip()
                                if seg_text:
                                    kept.append(seg_text)
                            log(f"Segment filter: {len(kept)}/{len(segments)} kept")
                            if kept:
                                text = ' '.join(kept).strip()
                                return (text, None) if text else (None, "Empty")
                            elif segments:
                                # All segments filtered - fall back to full unfiltered text
                                # rather than silently dropping a valid transcription.
                                fallback = body.get('text', '').strip()
                                if fallback:
                                    log(
                                        "All segments filtered but full text exists - "
                                        "using unfiltered text as fallback",
                                        "WARN"
                                    )
                                    return fallback, None
                                log("All segments filtered and no fallback text", "WARN")
                                return None, "Empty"
                            # segments list was empty, fall through to plain text

                        # Fall back to plain text field
                        text = body.get('text', '').strip()
                        return (text, None) if text else (None, "Empty")
                    except requests.exceptions.ConnectionError as e:
                        if attempt == 0:
                            log(f"Connection error, refreshing session: {e}")
                            self._session.close()
                            self._session = requests.Session()
                            f.seek(0)  # Reset file position for retry
                            continue
                        raise
        except requests.exceptions.ConnectionError:
            return None, "The WhisperKit server is not responding."
        except requests.exceptions.Timeout:
            return None, "The WhisperKit server took too long to answer."
        except requests.exceptions.HTTPError as e:
            status = e.response.status_code if e.response is not None else "error"
            return None, f"The WhisperKit server answered with an error ({status})."
        except Exception as e:
            return None, f"WhisperKit transcription failed: {e}"

    def close(self) -> None:
        try:
            self._session.close()
        except Exception:
            pass

        try:
            atexit.unregister(self.close)
        except Exception:
            pass

        if self._log_handle is not None:
            try:
                self._log_handle.close()
            except Exception:
                pass
            self._log_handle = None

        if self._process is None:
            return

        log("Killing WhisperKit server...", "INFO")
        if self._process.poll() is None:
            try:
                self._process.kill()
                self._process.wait(timeout=3)
                log("WhisperKit server killed", "OK")
            except Exception as e:
                log(f"Failed to kill tracked process: {e}", "WARN")
        self._process = None
