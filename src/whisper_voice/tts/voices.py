# SPDX-License-Identifier: MIT
# Copyright (c) 2025-2026 Soroush Yousefpour
"""Kokoro voices on this Mac: names, labels, and which ones this install can speak.

Kept free of audio and MLX imports so the CLI can list and check voices
without loading the model.
"""

from pathlib import Path

# A voice name starts with two letters: language, then gender (af_heart is
# American English, female).
_LANGUAGES = {
    "a": "American English",
    "b": "British English",
    "e": "Spanish",
    "f": "French",
    "h": "Hindi",
    "i": "Italian",
    "p": "Brazilian Portuguese",
}
# Kokoro ships these voices too, but their text front ends (pyopenjtalk for
# Japanese, the Mandarin G2P) are not part of this install.
_UNSUPPORTED_LANGUAGES = {
    "j": "Japanese",
    "z": "Mandarin Chinese",
}
_GENDERS = {"f": "female", "m": "male"}

# Kokoro's own quality grades, best first. Shown so a user can find the most
# natural voices without listening to all of them.
RECOMMENDED_VOICES = ("af_heart", "af_bella", "af_nicole", "bf_emma")


class VoiceError(ValueError):
    """A voice name that cannot be used, with a sentence the user can act on."""


def voice_label(name: str) -> str:
    """Human label for a voice name, for example "American English, female"."""
    language = _LANGUAGES.get(name[:1]) or _UNSUPPORTED_LANGUAGES.get(name[:1]) or "Unknown language"
    gender = _GENDERS.get(name[1:2])
    return f"{language}, {gender}" if gender else language


def _language_rank(name: str) -> int:
    order = list(_LANGUAGES)
    return order.index(name[:1]) if name[:1] in order else len(order)


def voices_in_folder(model_dir: Path) -> list[str]:
    """Voices this install can speak from a Kokoro model folder, English first."""
    voices_dir = Path(model_dir) / "voices"
    names = {
        p.stem for p in voices_dir.glob("*.safetensors")
        if p.is_file() and p.stem[:1] in _LANGUAGES and p.stem[1:2] in _GENDERS
    }
    return sorted(names, key=lambda n: (_language_rank(n), n[1:2], n))


def installed_voices(model: str) -> list[str]:
    """Voices of the configured Kokoro model, read from disk.

    Raises VoiceError when the model is not on this Mac or has no voices.
    """
    from ..engines.status import kokoro_model_spec

    try:
        path = kokoro_model_spec(model).load_path
    except ValueError as exc:
        raise VoiceError(f"The Kokoro model setting is not usable: {exc}") from None
    if path is None:
        raise VoiceError("The Kokoro voice model is not on this Mac. Download it with: wh models download kokoro")
    voices = voices_in_folder(path)
    if not voices:
        raise VoiceError(f"The Kokoro model at {path} has no voices. Download it again with: wh models download kokoro")
    return voices


def check_voice(name: str, available: list[str]) -> None:
    """Raise VoiceError unless ``name`` is one of ``available``."""
    if not name:
        raise VoiceError("The voice name is empty. List the voices with: wh whisper --voices")
    if name in available:
        return
    unsupported = _UNSUPPORTED_LANGUAGES.get(name[:1])
    if unsupported and name[1:2] in _GENDERS and "_" in name:
        raise VoiceError(f"Voice '{name}' is {unsupported}, which this install cannot speak. List the voices with: wh whisper --voices")
    raise VoiceError(f"Unknown voice '{name}'. List the voices with: wh whisper --voices")
