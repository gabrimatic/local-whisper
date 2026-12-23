# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""TTS provider registry and factory."""

from collections.abc import Callable
from dataclasses import dataclass

from .base import TTSProvider


@dataclass
class TTSProviderInfo:
    id: str
    name: str
    description: str
    factory: Callable[[], TTSProvider]


def _kokoro_factory() -> TTSProvider:
    from .kokoro_tts import KokoroTTSProvider
    return KokoroTTSProvider()


def _phonon_factory() -> TTSProvider:
    from .kokoro_tts import PhononTTSProvider
    return PhononTTSProvider()


def _ming_factory() -> TTSProvider:
    from .kokoro_tts import MingTTSProvider
    return MingTTSProvider()


TTS_REGISTRY: dict[str, TTSProviderInfo] = {
    "kokoro": TTSProviderInfo(
        id="kokoro",
        name="Kokoro",
        description="Kokoro-82M via mlx-audio: many languages, adjustable speed",
        factory=_kokoro_factory,
    ),
    "phonon": TTSProviderInfo(
        id="phonon",
        name="Phonon",
        description="Phonon 31M by Gradium: English, starts speaking at once, lightest",
        factory=_phonon_factory,
    ),
    "ming": TTSProviderInfo(
        id="ming",
        name="Ming-3.0",
        description="Ming-3.0 TTS 0.5B via mlx-audio: the most natural, 3 GB download",
        factory=_ming_factory,
    ),
}

# Download and progress id of each voice model, as the Settings panel knows it.
TTS_TARGETS = {"kokoro": "kokoro_tts", "phonon": "phonon_tts", "ming": "ming_tts"}


def active_tts_settings(cfg) -> tuple[str, str, str, float]:
    """(provider, model, voice, speed) of the voice model in use.

    Only Kokoro has a speed setting; the others always speak at 1.0.
    """
    provider = cfg.tts.provider
    if provider == "phonon":
        return provider, cfg.phonon_tts.model, cfg.phonon_tts.voice, 1.0
    if provider == "ming":
        return provider, cfg.ming_tts.model, cfg.ming_tts.voice, 1.0
    return "kokoro", cfg.kokoro_tts.model, cfg.kokoro_tts.voice, cfg.kokoro_tts.speed


def create_tts_provider(provider_id: str) -> TTSProvider:
    info = TTS_REGISTRY.get(provider_id)
    if info is None:
        raise ValueError(f"Unknown TTS provider: {provider_id}")
    return info.factory()


def get_tts_provider_info(provider_id: str) -> TTSProviderInfo:
    return TTS_REGISTRY.get(provider_id)
