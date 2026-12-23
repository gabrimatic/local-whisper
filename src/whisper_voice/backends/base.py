# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Base grammar backend interface for Local Whisper.

All grammar correction backends must inherit from GrammarBackend
and implement the required methods.
"""

import re
from abc import ABC, abstractmethod
from urllib.parse import urlsplit

from ..engines.remote_support import LOCATION_INTERNET, classify_host

# Shared constants
ERROR_TRUNCATE_LENGTH = 50  # Consistent error message truncation
DEFAULT_CONNECT_TIMEOUT = 10  # Default connection timeout in seconds
SERVER_MESSAGE_LENGTH = 120  # Longest server error detail we surface

_URL_RE = re.compile(r"https?://[^\s'\"<>]+")


def safe_url(url: str) -> str:
    """scheme://host[:port] only: no credentials, path or query in logs."""
    try:
        parts = urlsplit(url)
        host = parts.hostname or ""
        if ":" in host:
            host = f"[{host}]"
        port = f":{parts.port}" if parts.port else ""
        return f"{parts.scheme}://{host}{port}" if parts.scheme and host else "<invalid address>"
    except ValueError:
        return "<invalid address>"


def redact_urls(text: str) -> str:
    """Replace every URL in a message with its safe_url form."""
    return _URL_RE.sub(lambda m: safe_url(m.group(0)), str(text))


def endpoint_location(url: str) -> tuple[str | None, str | None]:
    """Classify a backend URL. Returns (location, error).

    This Mac and private-network addresses may use http; a host on the
    internet must use https so text never crosses the internet in clear.
    """
    try:
        parts = urlsplit(url or "")
        host = parts.hostname
    except ValueError:
        return None, "The server address is not valid"
    scheme = (parts.scheme or "").lower()
    if scheme not in ("http", "https") or not host:
        return None, "The server address must start with http:// or https://"
    location = classify_host(host)
    if location == LOCATION_INTERNET and scheme != "https":
        return location, "Use https:// for a server on the internet"
    return location, None


class GrammarBackend(ABC):
    """
    Abstract base class for grammar correction backends.

    Provides common text processing utilities and defines the interface
    that all grammar backends must implement.
    """

    @property
    @abstractmethod
    def name(self) -> str:
        """Human-readable name of the backend."""
        pass

    @abstractmethod
    def close(self) -> None:
        """Clean up resources when shutting down."""
        pass

    @abstractmethod
    def running(self) -> bool:
        """Check if the backend service is available."""
        pass

    @abstractmethod
    def start(self) -> bool:
        """
        Initialize and verify backend availability.

        Returns True if backend is ready, False otherwise.
        """
        pass

    @abstractmethod
    def fix(self, text: str) -> tuple[str, str | None]:
        """
        Fix grammar in the given text.

        Args:
            text: The text to correct.

        Returns:
            Tuple of (corrected_text, error_message).
            On success, error_message is None.
            On error, returns original text with error description.
        """
        pass

    @abstractmethod
    def fix_with_mode(self, text: str, mode_id: str) -> tuple[str, str | None]:
        """
        Fix text using a specific transformation mode.

        Args:
            text: The text to transform
            mode_id: The mode ID from MODE_REGISTRY

        Returns:
            Tuple of (transformed_text, error_message).
            On success, error_message is None.
            On error, returns original text with error description.
        """
        pass

    # ─────────────────────────────────────────────────────────────────
    # Shared utilities
    # ─────────────────────────────────────────────────────────────────

    def _get_timeout(self, timeout_config) -> tuple:
        """
        Get the (connect, read) timeout for requests.

        Args:
            timeout_config: Timeout from config (0 = no read limit)

        Returns:
            (connect, read). Connect is always finite; read is None only
            when the config asks for no limit.
        """
        if timeout_config and timeout_config > 0:
            return (min(DEFAULT_CONNECT_TIMEOUT, timeout_config), timeout_config)
        return (DEFAULT_CONNECT_TIMEOUT, None)

    def _truncate_error(self, error: str) -> str:
        """Truncate error message to consistent length, without URLs."""
        return redact_urls(error)[:ERROR_TRUNCATE_LENGTH]

    @staticmethod
    def _http_error_message(response) -> str:
        """'HTTP <status>: <server message>' for a failed response."""
        status = getattr(response, "status_code", None) or "error"
        detail = ""
        try:
            payload = response.json()
        except Exception:
            payload = None
        if isinstance(payload, dict):
            err = payload.get("error")
            if isinstance(err, dict):
                err = err.get("message")
            detail = str(err or payload.get("message") or payload.get("detail") or "")
        elif response is not None:
            try:
                detail = response.text or ""
            except Exception:
                detail = ""
        detail = redact_urls(" ".join(detail.split()))[:SERVER_MESSAGE_LENGTH]
        if isinstance(status, int) and 300 <= status < 400:
            detail = "the server redirected. Use the final address"
        return f"HTTP {status}: {detail}" if detail else f"HTTP {status}"

    # ─────────────────────────────────────────────────────────────────
    # Shared text processing utilities
    # ─────────────────────────────────────────────────────────────────

    def _split_lossless(self, text: str, max_chars: int) -> list[tuple[str, str]]:
        """Split text into (chunk, trailing_separator) pairs.

        Joining every chunk + separator reproduces the input EXACTLY. The
        old splitter collapsed all newlines and rejoined with a hardcoded
        "\\n\\n", so chunked proofreading mangled bullet lists and line
        breaks the prompt explicitly promises to preserve.

        Chunks break preferentially at newline runs, then at sentence
        boundaries, then hard-split. Each chunk is at most max_chars except
        when a single unbreakable atom exceeds it.
        """
        if max_chars <= 0 or len(text) <= max_chars:
            return [(text, "")]

        # Atoms are (piece, following_separator) where separators are the
        # exact whitespace runs removed from between pieces.
        atoms: list[tuple[str, str]] = []
        parts = re.split(r'(\n[ \t]*(?:\n[ \t]*)*)', text)
        for i in range(0, len(parts), 2):
            piece = parts[i]
            sep = parts[i + 1] if i + 1 < len(parts) else ""
            if len(piece) <= max_chars:
                atoms.append((piece, sep))
                continue
            sub = re.split(r'((?<=[.!?])[ \t]+)', piece)
            sub_atoms: list[tuple[str, str]] = []
            for j in range(0, len(sub), 2):
                sp = sub[j]
                ssep = sub[j + 1] if j + 1 < len(sub) else ""
                if len(sp) <= max_chars:
                    sub_atoms.append((sp, ssep))
                    continue
                for k in range(0, len(sp), max_chars):
                    seg = sp[k:k + max_chars]
                    seg_sep = ssep if k + max_chars >= len(sp) else ""
                    sub_atoms.append((seg, seg_sep))
            if sub_atoms:
                last_piece, last_sep = sub_atoms[-1]
                sub_atoms[-1] = (last_piece, last_sep + sep)
            atoms.extend(sub_atoms)

        # Greedy packing that keeps intra-chunk separators verbatim.
        chunks: list[tuple[str, str]] = []
        current = ""
        current_sep = ""
        for piece, sep in atoms:
            if not current and not current_sep:
                current, current_sep = piece, sep
                continue
            candidate = current + current_sep + piece
            if len(candidate) > max_chars:
                chunks.append((current, current_sep))
                current, current_sep = piece, sep
            else:
                current, current_sep = candidate, sep
        chunks.append((current, current_sep))
        return chunks

    def _fix_in_chunks(self, text: str, max_chars: int, mode_id: str) -> tuple[str, str | None]:
        """Run fix_with_mode over lossless chunks, preserving separators."""
        pieces = self._split_lossless(text, max_chars)
        log_name = self.name
        from ..utils import log
        log(f"{log_name}: splitting {len(text)} chars into {len(pieces)} chunks", "INFO")
        results: list[str] = []
        for i, (chunk, sep) in enumerate(pieces):
            if chunk.strip():
                log(f"{log_name}: processing chunk {i + 1}/{len(pieces)} ({len(chunk)} chars)", "INFO")
                fixed, err = self.fix_with_mode(chunk, mode_id)
                if err:
                    return text, err
            else:
                fixed = chunk
            results.append(fixed + sep)
        return "".join(results), None

    def _normalize_leading_spaces(self, text: str) -> str:
        """
        Normalize leading spaces in output.

        Some models add a single leading space to each line.
        This removes that artifact while preserving intentional indentation.
        """
        lines = text.splitlines()
        non_empty = [line for line in lines if line.strip()]

        if not non_empty:
            return text

        # Don't modify if tabs are used (intentional formatting)
        if any(line.startswith("\t") for line in non_empty):
            return text

        # If all non-empty lines start with exactly one space, remove it
        if all(line.startswith(" ") and not line.startswith("  ") for line in non_empty):
            return "\n".join(
                line[1:] if line.startswith(" ") else line
                for line in lines
            )

        return text

    # Label prefixes, e.g. "Corrected:", "Here is the corrected text:"
    _LABEL_PATTERNS = [
        r'^corrected(?:\s+text)?:\s*',
        r'^output:\s*',
        r'^fixed(?:\s+text)?:\s*',
        r'^edited(?:\s+text)?:\s*',
        r'^result:\s*',
        r'^here(?:\s+is|\s+are|\'s)\s+(?:the\s+)?(?:corrected|fixed|edited)(?:\s+text)?:\s*',
        r'^the\s+corrected(?:\s+text)?\s+is:\s*',
    ]

    # Conversational openers, e.g. "Sure, I'll fix this."
    _OPENER_PATTERNS = [
        # "Sure" variants - only match when followed by conversational patterns
        r'^sure[,!.]\s+(?:i\'ll|i will|let me|here\'s|here is)[^.!?\n]*[.!?]?\s*',
        r'^sure[,!]\s*$',  # Just "Sure!" or "Sure,"
        r'^sure[,!]\s+',   # "Sure, " followed by anything (remove just the prefix)

        # "I'll/I will/I've" variants - only match specific helper phrases
        r'^i\'ll\s+(?:fix|correct|edit|help|clean)[^.!?\n]*[.!?]\s*',
        r'^i will\s+(?:fix|correct|edit|help|clean)[^.!?\n]*[.!?]\s*',
        r'^i\'ve\s+(?:corrected|fixed|edited|cleaned)[^.!?\n]*[.!?]\s*',
        r'^i have\s+(?:corrected|fixed|edited|cleaned)[^.!?\n]*[.!?]\s*',

        # "Here" variants
        r'^here\'s\s+(?:the\s+)?(?:corrected|fixed|edited|cleaned)[^:]*:\s*',
        r'^here is\s+(?:the\s+)?(?:corrected|fixed|edited|cleaned|text)[^:]*:\s*',
        r'^here you go[,!.]?\s*',

        # "Let me" variants - only match specific helper phrases
        r'^let me\s+(?:fix|correct|edit|help|clean)[^.!?\n]*[.!?]\s*',

        # "Of course" / "Certainly" variants
        r'^of course[,!.]?\s*',
        r'^certainly[,!.]?\s*',
        r'^absolutely[,!.]?\s*',

        # "Share" typo (ASR artifact for "Sure")
        r'^share,?\s+(?:i\'ll|i will|let me)[^.!?\n]*[.!?]?\s*',

        # Generic acknowledgment patterns
        r'^(?:okay|ok)[,!.]\s+(?:here\'s|here is|i\'ll|let me)[^.!?\n]*[.!?]?\s*',
        r'^(?:alright|all right)[,!.]?\s+(?:here|i\'ll|let me)[^.!?\n]*[.!?]?\s*',
    ]

    # Trailing meta-commentary, e.g. "Let me know if you need more changes."
    _TRAILER_PATTERNS = [
        r'\s*let me know if[^.!?\n]*[.!?]?\s*$',
        r'\s*i hope this helps[.!?]?\s*$',
        r'\s*feel free to[^.!?\n]*[.!?]?\s*$',
        r'\s*is there anything else[^.!?\n]*[.!?]?\s*$',
        r'\s*please let me know[^.!?\n]*[.!?]?\s*$',
    ]

    @staticmethod
    def _echoes_input_prefix(matched: str, original: str | None) -> bool:
        """True when the matched artifact is really the user's own text.

        A proofread result closely echoes its input, so any prefix the model
        'added' that ALSO starts the input text (e.g. a sentence that begins
        with "Sure, ..." or "Result: ...") is legitimate content — stripping
        it would corrupt the user's text before it gets pasted back over
        their selection.
        """
        if original is None:
            return False
        fragment = matched.strip().lower()
        if not fragment:
            return False
        return original.strip().lower().startswith(fragment)

    @staticmethod
    def _echoes_input_suffix(matched: str, original: str | None) -> bool:
        """Suffix twin of _echoes_input_prefix."""
        if original is None:
            return False
        fragment = matched.strip().lower()
        if not fragment:
            return False
        return original.strip().lower().endswith(fragment)

    def _clean_result(self, result: str, original: str | None = None) -> str:
        """
        Clean common artifacts from model output.

        Removes conversational prefixes, meta-commentary, and formatting
        artifacts that models sometimes add despite instructions. When
        ``original`` (the input text) is provided, nothing that echoes the
        input is ever stripped — the model faithfully returning the user's
        own "Sure, sounds good." must survive cleaning intact.
        """
        result = result.strip()

        # Strip symmetric wrapping quotes only when the input wasn't quoted.
        for quote in ('"', "'"):
            if (
                len(result) >= 2
                and result.startswith(quote)
                and result.endswith(quote)
                and not (original or "").strip().startswith(quote)
                and not (original or "").strip().endswith(quote)
            ):
                result = result[1:-1].strip()

        # Iterate to a fixpoint (an opener can hide a label prefix behind
        # it), and never let a single strip erase the whole result — if an
        # "artifact" IS the entire text, it's the content.
        for _ in range(3):
            before = result
            for pattern in self._LABEL_PATTERNS + self._OPENER_PATTERNS:
                m = re.match(pattern, result, flags=re.IGNORECASE)
                if not m or not m.group(0):
                    continue
                if self._echoes_input_prefix(m.group(0), original):
                    continue
                candidate = result[m.end():]
                if candidate.strip():
                    result = candidate
            for pattern in self._TRAILER_PATTERNS:
                m = re.search(pattern, result, flags=re.IGNORECASE)
                if not m or not m.group(0):
                    continue
                if self._echoes_input_suffix(m.group(0), original):
                    continue
                candidate = result[:m.start()]
                if candidate.strip():
                    result = candidate
            if result == before:
                break

        # Unwrap a markdown code fence the model added — but never one the
        # user's own text started with.
        if not (original or "").lstrip().startswith("```"):
            code_block_match = re.match(
                r'^```[a-zA-Z]*\s*\n?(.*?)\n?```\s*$',
                result,
                re.DOTALL,
            )
            if code_block_match:
                result = code_block_match.group(1).strip()

        # Models sometimes end lines with markdown hard breaks (two spaces
        # before the newline). Pasted into a text field those are stray
        # spaces — drop them unless the user's own text already had them.
        if not re.search(r"[ \t]+\n", original or ""):
            result = re.sub(r"[ \t]+\n", "\n", result)

        return result.strip()
