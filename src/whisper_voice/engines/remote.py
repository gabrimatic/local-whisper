# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Remote transcription engine for Local Whisper.

Sends a finished recording to a speech-to-text model hosted somewhere else: a
cloud provider, a server on the local network, or another process on this
Mac. It speaks the de facto standard request, ``POST …/audio/transcriptions``
as multipart form data, which hosted APIs and self-hosted servers both accept.

This is the only engine that can move audio off the Mac. It is never the
default, it never falls back to anything on its own, and every surface labels
where the audio goes.
"""

from __future__ import annotations

import io
import time
import wave
from dataclasses import dataclass
from pathlib import Path

import numpy as np
import requests

from ..config import get_config
from ..utils import log
from .base import TranscriptionEngine
from .remote_support import (
    RemoteConfigError,
    RemoteEndpoint,
    api_key_for,
    redact,
    resolve_endpoint,
)

CONNECT_TIMEOUT_SECONDS = 10
DEFAULT_READ_TIMEOUT_SECONDS = 120
PROBE_TIMEOUT_SECONDS = 8
MAX_ATTEMPTS = 3
MAX_RETRY_WAIT_SECONDS = 20
# Whisper-family prompts are capped at 224 tokens; stay well inside it.
MAX_PROMPT_CHARS = 800
MAX_HINT_TERMS = 100
# Where to look for a quiet moment before a forced split of long audio.
_SPLIT_SEARCH_SECONDS = 20.0
_SPLIT_FRAME_SECONDS = 0.25
_MIN_CHUNK_SECONDS = 30.0
_USER_AGENT = "local-whisper"


@dataclass(frozen=True)
class ProbeResult:
    """Outcome of a reachability and credentials check."""

    ok: bool
    message: str
    models: tuple[str, ...] = ()


class _RemoteError(Exception):
    """A request failed in a way worth telling the user about."""

    def __init__(
        self,
        message: str,
        *,
        retryable: bool = False,
        retry_after: float | None = None,
        rejected: bool = False,
    ):
        super().__init__(message)
        self.retryable = retryable
        self.retry_after = retry_after
        # The server refused the request itself (bad or unknown parameter).
        self.rejected = rejected


def _error_detail(response: requests.Response) -> str:
    """Pull the server's own error sentence out of a response body."""
    try:
        body = response.json()
    except ValueError:
        text = (response.text or "").strip()
        # An HTML error page is noise, not a reason.
        if text.startswith("<"):
            return ""
        return " ".join(text.split())[:200]
    if isinstance(body, dict):
        err = body.get("error")
        if isinstance(err, dict):
            for key in ("message", "msg", "detail", "code"):
                if err.get(key):
                    return " ".join(str(err[key]).split())[:200]
        if isinstance(err, str) and err.strip():
            return " ".join(err.split())[:200]
        for key in ("message", "detail"):
            value = body.get(key)
            if isinstance(value, str) and value.strip():
                return " ".join(value.split())[:200]
    return ""


def _retry_after_seconds(response: requests.Response) -> float | None:
    raw = response.headers.get("Retry-After", "").strip()
    if not raw:
        return None
    try:
        return max(0.0, float(raw))
    except ValueError:
        return None


def _http_error(response: requests.Response, endpoint: RemoteEndpoint, model: str, has_key: bool) -> _RemoteError:
    status = response.status_code
    detail = _error_detail(response)
    suffix = f" ({detail})" if detail else ""
    host = endpoint.host
    if status in (301, 302, 303, 307, 308):
        return _RemoteError(
            f"{host} redirected the request. Enter the server's final address "
            "so audio is not sent to an unexpected host."
        )
    if status == 400:
        return _RemoteError(
            f"{host} rejected the request{suffix or '. Check the model name.'}",
            rejected=True,
        )
    if status == 401:
        if has_key:
            return _RemoteError(f"{host} rejected the API key. Check or replace the key.")
        return _RemoteError(f"{host} needs an API key. Add it in Settings or with: lw remote key")
    if status == 403:
        return _RemoteError(f"{host} denied access{suffix or '. The key may lack permission for this model.'}")
    if status == 404:
        return _RemoteError(
            f"{host} has no transcription endpoint or no model named '{model}'. "
            "Check the address and the model name."
        )
    if status == 413:
        return _RemoteError(f"{host} says the recording is too large. Lower the upload limit in Settings.")
    if status == 415:
        return _RemoteError(f"{host} does not accept this audio format{suffix}.")
    if status == 422:
        return _RemoteError(f"{host} could not read the request{suffix}.", rejected=True)
    if status == 429:
        return _RemoteError(
            f"{host} is rate limiting or the account is out of quota{suffix}.",
            retryable=True,
            retry_after=_retry_after_seconds(response),
        )
    if status in (408, 409, 425) or status >= 500:
        return _RemoteError(
            f"{host} had a server error ({status}){suffix}.",
            retryable=True,
            retry_after=_retry_after_seconds(response),
        )
    return _RemoteError(f"{host} returned an unexpected response ({status}){suffix}.")


def _connection_error(exc: Exception, endpoint: RemoteEndpoint) -> _RemoteError:
    host = endpoint.host
    text = str(exc).lower()
    if isinstance(exc, requests.exceptions.SSLError) or "certificate" in text or "ssl" in text:
        return _RemoteError(
            f"The secure connection to {host} failed (certificate problem). "
            "Nothing was sent."
        )
    if isinstance(exc, requests.exceptions.ConnectTimeout):
        return _RemoteError(f"{host} did not answer in time. Check the address and your connection.", retryable=True)
    if isinstance(exc, requests.exceptions.ReadTimeout):
        return _RemoteError(f"{host} took too long to transcribe. Raise the timeout in Settings or try again.")
    if any(marker in text for marker in ("name or service not known", "nodename nor servname", "failed to resolve", "name resolution")):
        return _RemoteError(f"{host} could not be found. Check the address and your internet connection.", retryable=True)
    if "connection refused" in text:
        return _RemoteError(f"Nothing is listening at {host}. Start the server or check the port.", retryable=True)
    return _RemoteError(f"Could not reach {host}. Check your connection.", retryable=True)


def _wav_bytes(samples: np.ndarray, sample_rate: int) -> bytes:
    buffer = io.BytesIO()
    with wave.open(buffer, "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(sample_rate)
        out.writeframes(samples.astype(np.int16, copy=False).tobytes())
    return buffer.getvalue()


def _read_wav(path: Path) -> tuple[np.ndarray, int]:
    """Read a PCM wav as mono int16 samples."""
    with wave.open(str(path), "rb") as src:
        channels = src.getnchannels()
        width = src.getsampwidth()
        rate = src.getframerate()
        frames = src.readframes(src.getnframes())
    if width != 2:
        raise ValueError("unsupported sample width")
    samples = np.frombuffer(frames, dtype=np.int16)
    if channels > 1:
        usable = (len(samples) // channels) * channels
        samples = samples[:usable].reshape(-1, channels).mean(axis=1).astype(np.int16)
    return samples, rate


def split_points(samples: np.ndarray, sample_rate: int, max_chunk_seconds: float) -> list[tuple[int, int]]:
    """Split long audio into chunks no longer than max_chunk_seconds.

    Each cut lands on the quietest quarter second in the last stretch of its
    window, so a word is not sliced in half where a pause was available.
    """
    total = len(samples)
    max_len = max(int(max_chunk_seconds * sample_rate), int(_MIN_CHUNK_SECONDS * sample_rate))
    if total <= max_len:
        return [(0, total)]
    frame = max(1, int(_SPLIT_FRAME_SECONDS * sample_rate))
    search = int(min(_SPLIT_SEARCH_SECONDS, max_chunk_seconds / 3) * sample_rate)
    chunks: list[tuple[int, int]] = []
    start = 0
    while total - start > max_len:
        window_end = start + max_len
        search_start = max(start + frame, window_end - search)
        best_cut = window_end
        best_energy = None
        position = search_start
        while position + frame <= window_end:
            segment = samples[position:position + frame].astype(np.float64)
            energy = float(np.mean(segment * segment)) if len(segment) else 0.0
            if best_energy is None or energy < best_energy:
                best_energy = energy
                best_cut = position + frame // 2
            position += frame
        chunks.append((start, best_cut))
        start = best_cut
    if total > start:
        chunks.append((start, total))
    return chunks


class RemoteEngine(TranscriptionEngine):
    """Transcribe through a hosted or self-hosted speech-to-text server."""

    def __init__(self):
        self._session: requests.Session | None = None
        self._ready = False
        self.last_error = ""

    @property
    def name(self) -> str:
        return "Remote server"

    @property
    def supports_long_audio(self) -> bool:
        # Long recordings are split here, against the server's own limits.
        return True

    # ------------------------------------------------------------------
    # Configuration
    # ------------------------------------------------------------------

    @staticmethod
    def _settings():
        return get_config().remote

    def _resolve(self) -> tuple[RemoteEndpoint, str]:
        """Return (endpoint, model) or raise RemoteConfigError."""
        cfg = self._settings()
        endpoint = resolve_endpoint(str(cfg.base_url))
        model = str(cfg.model).strip()
        if not model:
            raise RemoteConfigError("Enter the model name the server should use.")
        if any(ord(ch) < 32 for ch in model) or len(model) > 200:
            raise RemoteConfigError("That model name is not valid.")
        return endpoint, model

    def _headers(self, key: str | None, endpoint: RemoteEndpoint) -> dict[str, str]:
        headers = {"User-Agent": _USER_AGENT, "Accept": "application/json"}
        if key:
            headers["Authorization"] = f"Bearer {key}"
            # Azure-hosted deployments authenticate with their own header.
            if endpoint.host.endswith(".azure.com") or endpoint.host.endswith(".azure-api.net"):
                headers["api-key"] = key
        return headers

    def _get_session(self) -> requests.Session:
        if self._session is None:
            session = requests.Session()
            # Certificate verification is never configurable for this engine.
            session.verify = True
            self._session = session
        return self._session

    def _reset_session(self) -> None:
        if self._session is not None:
            try:
                self._session.close()
            except Exception:
                pass
            self._session = None

    # ------------------------------------------------------------------
    # Lifecycle
    # ------------------------------------------------------------------

    def start(self) -> bool:
        """Validate settings. Never touches the network.

        Reachability is checked when the user switches to this engine
        (``probe``) and on every request. Startup must not depend on the
        network, or a Mac that boots offline would have no working service to
        open Settings in.
        """
        try:
            endpoint, model = self._resolve()
        except RemoteConfigError as exc:
            self._ready = False
            self.last_error = str(exc)
            log(f"Remote server is not set up: {exc}", "ERR")
            return False
        self._ready = True
        self.last_error = ""
        log(
            f"Remote server ready: {endpoint.host} ({endpoint.location_label}), model {model}",
            "OK",
        )
        if endpoint.is_off_device:
            log(f"Audio for transcription is sent to {endpoint.host}", "INFO")
        return True

    def running(self) -> bool:
        return self._ready

    def unload(self) -> None:
        """Nothing is held in memory; drop idle connections only."""
        self._reset_session()

    def close(self) -> None:
        self._reset_session()
        self._ready = False

    # ------------------------------------------------------------------
    # Reachability check
    # ------------------------------------------------------------------

    def probe(self) -> ProbeResult:
        """Check address, credentials and (where the server lists them) the model."""
        try:
            endpoint, model = self._resolve()
        except RemoteConfigError as exc:
            return ProbeResult(False, str(exc))
        key, _source = api_key_for(endpoint)
        if endpoint.models_url is None:
            return ProbeResult(True, f"{endpoint.host} is set up. It cannot be checked until the first recording.")
        try:
            response = self._get_session().get(
                endpoint.models_url,
                headers=self._headers(key, endpoint),
                timeout=(CONNECT_TIMEOUT_SECONDS, PROBE_TIMEOUT_SECONDS),
                allow_redirects=False,
            )
        except requests.exceptions.RequestException as exc:
            self._reset_session()
            return ProbeResult(False, str(_connection_error(exc, endpoint)))
        status = response.status_code
        if status in (401, 403):
            return ProbeResult(False, str(_http_error(response, endpoint, model, bool(key))))
        if status in (301, 302, 303, 307, 308):
            return ProbeResult(False, str(_http_error(response, endpoint, model, bool(key))))
        if status in (404, 405, 501):
            # Reachable, but this server does not list models.
            return ProbeResult(True, f"Connected to {endpoint.host}. This server does not list its models.")
        if status >= 400:
            return ProbeResult(False, str(_http_error(response, endpoint, model, bool(key))))
        models = _parse_model_ids(response)
        if models and model not in models:
            return ProbeResult(
                False,
                f"Connected to {endpoint.host}, but it has no model named '{model}'.",
                models,
            )
        return ProbeResult(True, f"Connected to {endpoint.host}.", models)

    # ------------------------------------------------------------------
    # Transcription
    # ------------------------------------------------------------------

    def transcribe(self, path: Path) -> tuple[str | None, str | None]:
        if not path or not Path(path).exists():
            return None, "No audio"
        try:
            endpoint, model = self._resolve()
        except RemoteConfigError as exc:
            return None, str(exc)
        key, _source = api_key_for(endpoint)
        cfg = self._settings()
        started = time.monotonic()
        try:
            uploads = self._prepare_uploads(Path(path), cfg)
        except Exception as exc:
            return None, f"Could not read the recording: {exc}"

        texts: list[str] = []
        try:
            for index, (filename, payload) in enumerate(uploads):
                if len(uploads) > 1:
                    log(f"Remote: sending part {index + 1}/{len(uploads)}", "INFO")
                text = self._post_with_retry(endpoint, model, key, filename, payload, cfg)
                if text:
                    texts.append(text)
        except _RemoteError as exc:
            message = redact(str(exc), key)
            self.last_error = message
            log(f"Remote transcription failed: {message}", "ERR")
            return None, message
        except Exception as exc:  # defensive: never leak a key through a traceback string
            message = redact(f"Remote transcription failed: {exc}", key)
            self.last_error = message
            log(message, "ERR")
            return None, "Remote transcription failed. See the log for details."

        joined = " ".join(part.strip() for part in texts if part.strip()).strip()
        if not joined:
            return None, "The server returned no text for this recording."
        self.last_error = ""
        log(f"Remote: {time.monotonic() - started:.2f}s via {endpoint.host}", "INFO")
        return joined, None

    def _prepare_uploads(self, path: Path, cfg) -> list[tuple[str, bytes]]:
        """Return [(filename, wav bytes)] that respect the server's limits."""
        size_limit = max(1, int(cfg.max_upload_mb)) * 1024 * 1024
        max_seconds = float(cfg.max_chunk_seconds)
        raw = path.read_bytes()
        try:
            samples, rate = _read_wav(path)
        except Exception:
            # Not a PCM wav we can split. Send as-is if the server could take it.
            if len(raw) > size_limit:
                raise ValueError("it is larger than the upload limit and cannot be split") from None
            return [(path.name, raw)]
        if rate <= 0 or len(samples) == 0:
            raise ValueError("it is empty")
        duration = len(samples) / float(rate)
        # 16-bit mono PCM: two bytes per sample, plus a header's worth of slack.
        seconds_by_size = (size_limit - 4096) / float(rate * 2)
        chunk_seconds = min(seconds_by_size, max_seconds) if max_seconds > 0 else seconds_by_size
        if len(raw) <= size_limit and duration <= chunk_seconds:
            return [(path.name, raw)]
        chunks = split_points(samples, rate, chunk_seconds)
        return [
            (f"{path.stem}_part{index + 1}.wav", _wav_bytes(samples[start:end], rate))
            for index, (start, end) in enumerate(chunks)
            if end > start
        ]

    def _form_fields(
        self, endpoint: RemoteEndpoint, model: str, cfg
    ) -> tuple[list[tuple[str, str]], list[tuple[str, str]]]:
        """Return (required fields, optional hint fields) for one request.

        Services agree on the request but not on the names of the optional
        hints, so those are kept apart: if a server rejects them the request
        is sent once more without them instead of failing the dictation.
        """
        required = [("model", model), ("response_format", "json")]
        optional: list[tuple[str, str]] = []
        language = str(cfg.language or "").strip().lower()
        if language == "auto":
            language = ""
        own_prompt = " ".join(str(cfg.prompt or "").split())[:MAX_PROMPT_CHARS]
        terms = self._vocabulary_terms(cfg)

        host = endpoint.host
        if model.lower().startswith("gpt-transcribe"):
            # This model family takes a language list and literal keywords.
            if language:
                optional.append(("languages[]", language))
            if own_prompt:
                optional.append(("prompt", own_prompt))
            for term in terms[:MAX_HINT_TERMS]:
                if not any(ch in term for ch in "<>"):
                    optional.append(("keywords[]", term))
        elif host == "mistral.ai" or host.endswith(".mistral.ai"):
            if language:
                optional.append(("language", language))
            for term in ([own_prompt] if own_prompt else []) + terms[:MAX_HINT_TERMS]:
                optional.append(("context_bias", term))
        else:
            if language:
                optional.append(("language", language))
            prompt = ". ".join(part for part in (own_prompt, ", ".join(terms)) if part)
            if len(prompt) > MAX_PROMPT_CHARS - 1:
                prompt = prompt[:MAX_PROMPT_CHARS - 1].rsplit(",", 1)[0]
            if terms and prompt and prompt[-1] not in ".!?":
                # Whisper copies the style of its prompt: a term list that
                # trails off without a full stop makes it drop sentence-ending
                # punctuation from the transcription.
                prompt += "."
            if prompt:
                optional.append(("prompt", prompt))
        return required, optional

    @staticmethod
    def _vocabulary_terms(cfg) -> list[str]:
        """Preferred spellings from enabled Vocabulary rules."""
        if not cfg.use_vocabulary:
            return []
        replacements = getattr(get_config(), "replacements", None)
        if replacements is None or not getattr(replacements, "enabled", False):
            return []
        seen: set[str] = set()
        terms: list[str] = []
        for preferred in getattr(replacements, "rules", {}).values():
            term = " ".join(str(preferred).split())
            if term and term.casefold() not in seen:
                seen.add(term.casefold())
                terms.append(term)
        return sorted(terms, key=str.casefold)

    def _post_with_retry(
        self,
        endpoint: RemoteEndpoint,
        model: str,
        key: str | None,
        filename: str,
        payload: bytes,
        cfg,
    ) -> str:
        read_timeout = int(cfg.timeout) if int(cfg.timeout) > 0 else DEFAULT_READ_TIMEOUT_SECONDS
        required, optional = self._form_fields(endpoint, model, cfg)
        fields = required + optional
        attempt = 0
        while True:
            attempt += 1
            try:
                return self._post_once(endpoint, model, key, filename, payload, fields, read_timeout)
            except _RemoteError as exc:
                if exc.rejected and len(fields) > len(required):
                    # The server does not know one of the optional hints.
                    # Audio and model are still valid, so try without them.
                    log("Remote: the server rejected the language or spelling hints. Sending without them.", "WARN")
                    fields = required
                    continue
                if not exc.retryable or attempt >= MAX_ATTEMPTS:
                    raise
                wait = exc.retry_after if exc.retry_after is not None else float(2 ** (attempt - 1))
                if wait > MAX_RETRY_WAIT_SECONDS:
                    raise
                log(f"Remote: {redact(str(exc), key)} Retrying in {wait:.0f}s", "WARN")
                time.sleep(wait)

    def _post_once(
        self,
        endpoint: RemoteEndpoint,
        model: str,
        key: str | None,
        filename: str,
        payload: bytes,
        fields: list[tuple[str, str]],
        read_timeout: int,
    ) -> str:
        try:
            response = self._get_session().post(
                endpoint.transcriptions_url,
                headers=self._headers(key, endpoint),
                data=fields,
                files={"file": (filename, payload, "audio/wav")},
                timeout=(CONNECT_TIMEOUT_SECONDS, read_timeout),
                # A redirect would replay the audio (and for same-host hops the
                # key) to wherever the server points. Refuse and say so.
                allow_redirects=False,
            )
        except requests.exceptions.RequestException as exc:
            self._reset_session()
            raise _connection_error(exc, endpoint) from None
        if response.status_code != 200:
            raise _http_error(response, endpoint, model, bool(key))
        return _parse_transcript(response)


def _parse_transcript(response: requests.Response) -> str:
    """Accept the JSON shape and the plain-text shape servers answer with."""
    content_type = response.headers.get("Content-Type", "").lower()
    if "json" in content_type or response.text.lstrip().startswith(("{", "[")):
        try:
            body = response.json()
        except ValueError:
            body = None
        if isinstance(body, dict):
            text = body.get("text")
            if isinstance(text, str):
                return text.strip()
            segments = body.get("segments")
            if isinstance(segments, list):
                return " ".join(
                    str(seg.get("text", "")).strip() for seg in segments if isinstance(seg, dict)
                ).strip()
            if "error" in body:
                raise _RemoteError("The server answered with an error instead of text.")
            return ""
        if isinstance(body, str):
            return body.strip()
    return (response.text or "").strip()


def _parse_model_ids(response: requests.Response) -> tuple[str, ...]:
    try:
        body = response.json()
    except ValueError:
        return ()
    items = body.get("data") if isinstance(body, dict) else body
    if isinstance(body, dict) and not isinstance(items, list):
        items = body.get("models")
    if not isinstance(items, list):
        return ()
    ids: list[str] = []
    for item in items:
        if isinstance(item, dict):
            value = item.get("id") or item.get("name") or item.get("model")
        else:
            value = item
        if isinstance(value, str) and value.strip():
            ids.append(value.strip())
    return tuple(dict.fromkeys(ids))


__all__ = ["ProbeResult", "RemoteEngine", "split_points"]
