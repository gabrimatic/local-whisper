# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Build bounded, local-only ASR context from Vocabulary replacement rules."""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass

MAX_CONTEXT_CHARS = 4096
_PREFIX = "Vocabulary and preferred spellings: "


@dataclass(frozen=True)
class VocabularyContext:
    """A model prompt plus transparent inclusion/truncation metadata."""

    text: str | None
    included_rules: int
    eligible_rules: int
    truncated: bool


def _single_line(value: object) -> str:
    return " ".join(str(value).replace("\x00", "").split())


def _quote(value: str) -> str:
    return '"' + value.replace("\\", "\\\\").replace('"', '\\"') + '"'


def build_vocabulary_context(
    rules: Mapping[object, object],
    *,
    max_chars: int = MAX_CONTEXT_CHARS,
) -> VocabularyContext:
    """Convert enabled replacement rules into Qwen-compatible context.

    Empty replacements represent deletion rules and are intentionally omitted:
    asking an ASR model to recognize a word that the text pipeline deletes
    would work against the user's rule. The full spoken-to-preferred mapping is
    retained for every included rule.
    """
    if max_chars < len(_PREFIX) + 1:
        raise ValueError(f"max_chars must be at least {len(_PREFIX) + 1}")

    entries: list[str] = []
    seen: set[tuple[str, str]] = set()
    for raw_spoken, raw_replacement in sorted(
        rules.items(),
        key=lambda item: _single_line(item[0]).casefold(),
    ):
        spoken = _single_line(raw_spoken)
        preferred = _single_line(raw_replacement)
        if not spoken or not preferred:
            continue
        identity = (spoken.casefold(), preferred.casefold())
        if identity in seen:
            continue
        seen.add(identity)
        if spoken.casefold() == preferred.casefold():
            entries.append(_quote(preferred))
        else:
            entries.append(f"{_quote(preferred)} (spoken as {_quote(spoken)})")

    eligible = len(entries)
    included: list[str] = []
    for entry in entries:
        candidate = _PREFIX + "; ".join([*included, entry]) + "."
        if len(candidate) <= max_chars:
            included.append(entry)

    if not included:
        return VocabularyContext(None, 0, eligible, eligible > 0)
    return VocabularyContext(
        _PREFIX + "; ".join(included) + ".",
        len(included),
        eligible,
        len(included) < eligible,
    )


def build_term_list(rules: Mapping[object, object], *, max_chars: int = 800) -> str:
    """Preferred spellings as a short comma list, for models that take hints.

    Whisper-style prompts are capped at a couple of hundred tokens, so this is
    the bare terms without the spoken forms. The list ends with a full stop:
    Whisper copies the style of its prompt, and a prompt that trails off
    without one makes it drop sentence-ending punctuation and capitals from
    the transcription.
    """
    seen: set[str] = set()
    terms: list[str] = []
    for preferred in rules.values():
        term = _single_line(preferred)
        if term and term.casefold() not in seen:
            seen.add(term.casefold())
            terms.append(term)
    out = ""
    for term in sorted(terms, key=str.casefold):
        candidate = f"{out}, {term}" if out else term
        if len(candidate) + 1 > max_chars:
            break
        out = candidate
    if out and out[-1] not in ".!?":
        out += "."
    return out


__all__ = [
    "MAX_CONTEXT_CHARS",
    "VocabularyContext",
    "build_term_list",
    "build_vocabulary_context",
]
