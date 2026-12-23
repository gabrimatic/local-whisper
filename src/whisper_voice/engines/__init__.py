# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Transcription engines for Local Whisper.

To add a new engine:
1. Create a file under engines/ implementing TranscriptionEngine from base.py
2. Add an entry to ENGINE_REGISTRY below

Usage:
    from whisper_voice.engines import create_engine, ENGINE_REGISTRY

    engine = create_engine("whisperkit")
    if engine.start():
        text, error = engine.transcribe(path)
"""

from collections.abc import Callable
from dataclasses import dataclass

from .base import EngineCapability, TranscriptionEngine


@dataclass
class EngineInfo:
    """Metadata for a transcription engine."""
    id: str                              # Config identifier (e.g., "whisperkit")
    name: str                            # Display name (e.g., "WhisperKit")
    description: str                     # Short description for menu
    factory: Callable[[], TranscriptionEngine]  # Function to create instance
    capabilities: frozenset[EngineCapability] = frozenset()


def _create_parakeet() -> TranscriptionEngine:
    from .parakeet import ParakeetEngine
    return ParakeetEngine()


def _create_qwen3_asr() -> TranscriptionEngine:
    from .qwen3_asr import Qwen3ASREngine
    return Qwen3ASREngine()


def _create_mlx() -> TranscriptionEngine:
    from .mlx_engine import MLXEngine
    return MLXEngine()


def _create_whisperkit() -> TranscriptionEngine:
    from .whisperkit import WhisperKitEngine
    return WhisperKitEngine()


def _create_apple_speech() -> TranscriptionEngine:
    from .apple_speech import AppleSpeechEngine
    return AppleSpeechEngine()


def _create_remote() -> TranscriptionEngine:
    from .remote import RemoteEngine
    return RemoteEngine()


# ============================================================================
# ENGINE REGISTRY - Add new engines here
# ============================================================================
ENGINE_REGISTRY: dict[str, EngineInfo] = {
    "parakeet_v3": EngineInfo(
        id="parakeet_v3",
        name="Parakeet-TDT v3",
        description="On-device, fast, English and 24 European languages (default)",
        factory=_create_parakeet,
    ),
    "qwen3_asr": EngineInfo(
        id="qwen3_asr",
        name="Qwen3-ASR",
        description="On-device, 1.7B for quality or 0.6B for speed, detects the language",
        factory=_create_qwen3_asr,
        capabilities=frozenset({EngineCapability.CONTEXTUAL_PROMPTING}),
    ),
    "mlx": EngineInfo(
        id="mlx",
        name="Model library",
        description="More on-device models: Cohere Transcribe 2.0, Fluid Speech Pro, Whisper large-v3 turbo, Nemotron",
        factory=_create_mlx,
        capabilities=frozenset({EngineCapability.CONTEXTUAL_PROMPTING}),
    ),
    "whisperkit": EngineInfo(
        id="whisperkit",
        name="WhisperKit",
        description="On-device Whisper through a server on this Mac, 99 languages",
        factory=_create_whisperkit,
    ),
    "apple_speech": EngineInfo(
        id="apple_speech",
        name="Apple SpeechTranscriber",
        description="Apple-managed on-device transcription for macOS 26+",
        factory=_create_apple_speech,
    ),
    "remote": EngineInfo(
        id="remote",
        name="Remote server",
        description="A model hosted on a cloud service or your own server",
        factory=_create_remote,
    ),
}


def create_engine(engine_id: str) -> TranscriptionEngine:
    """
    Factory function to create a transcription engine instance.

    Args:
        engine_id: Engine ID from ENGINE_REGISTRY

    Returns:
        An instance of the requested engine.

    Raises:
        ValueError: If engine_id is not recognized.
    """
    if engine_id not in ENGINE_REGISTRY:
        available = ", ".join(ENGINE_REGISTRY.keys())
        raise ValueError(f"Unknown engine: {engine_id}. Available: {available}")

    return ENGINE_REGISTRY[engine_id].factory()


def get_engine_info(engine_id: str) -> EngineInfo | None:
    """Get metadata for an engine type."""
    return ENGINE_REGISTRY.get(engine_id)


def get_engine_choices() -> list[tuple[str, str]]:
    """Return [(id, name), ...] for all registered engines, for use in UI."""
    return [(info.id, info.name) for info in ENGINE_REGISTRY.values()]


def supports_engine_capability(engine_id: str, capability: EngineCapability) -> bool:
    """Whether a registered engine explicitly declares an optional capability."""
    info = get_engine_info(engine_id)
    return bool(info and capability in info.capabilities)


__all__ = [
    "TranscriptionEngine",
    "EngineCapability",
    "EngineInfo",
    "ENGINE_REGISTRY",
    "create_engine",
    "get_engine_info",
    "get_engine_choices",
    "supports_engine_capability",
]
