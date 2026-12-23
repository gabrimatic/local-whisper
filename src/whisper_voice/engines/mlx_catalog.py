# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Curated on-device models for the MLX engine.

Every entry here was loaded and run on Apple Silicon before it was listed.
A model setting that is not a catalog id is treated as a Hugging Face repo id
or a local folder, so new models work without waiting for a release; they
simply get no size estimate or per-model options.
"""

from __future__ import annotations

from dataclasses import dataclass

GB = 1024 ** 3


@dataclass(frozen=True)
class MLXModel:
    id: str                     # short id used in config and `wh engine mlx <id>`
    repo: str                   # Hugging Face repo
    name: str
    summary: str                # one line for the model picker
    languages: str              # human-readable language coverage
    approx_bytes: int           # download size, for the pre-download estimate
    files: tuple[str, ...]      # what to download from the repo
    required: tuple[str, ...]   # what must exist for the model to load
    subfolder: str = ""         # load from <snapshot>/<subfolder>
    needs_language: bool = False  # cannot auto-detect; a language must be chosen
    supports_clean_mode: bool = False
    supports_hints: bool = False
    license: str = ""


DEFAULT_MLX_MODEL = "fluid-speech-pro"

MLX_MODELS: tuple[MLXModel, ...] = (
    MLXModel(
        id="fluid-speech-pro",
        repo="FluidVoice-Labs/fluid-speech-pro-mlx",
        name="Fluid Speech Pro",
        summary="Most accurate for English and European languages. Can drop fillers by itself.",
        languages="English and 24 European languages",
        approx_bytes=int(2.4 * GB),
        files=("config.json", "model.safetensors", "clean-mode.safetensors", "LICENSE", "NOTICE"),
        required=("config.json", "model.safetensors"),
        supports_clean_mode=True,
        license="CC-BY-4.0",
    ),
    MLXModel(
        id="whisper-large-v3-turbo",
        repo="mlx-community/whisper-large-v3-turbo-asr-fp16",
        name="Whisper large-v3 turbo",
        summary="Widest language coverage, including Persian, Arabic, Chinese and Japanese.",
        languages="99 languages",
        approx_bytes=int(1.5 * GB),
        files=("*.json", "*.txt", "model.safetensors"),
        required=("config.json", "model.safetensors", "preprocessor_config.json", "tokenizer.json"),
        supports_hints=True,
        license="MIT",
    ),
    MLXModel(
        id="cohere-transcribe-2",
        repo="mlx-community/cohere-transcribe-2.0-8bit",
        name="Cohere Transcribe 2.0",
        summary="Most accurate here for English and German, and fast on long audio. 14 languages.",
        languages="14 languages, including English, German, French, Spanish, Arabic, Japanese and Chinese",
        approx_bytes=int(2.4 * GB),
        files=("*.json", "*.jinja", "model*.safetensors", "alignment_tokenizer/*.json"),
        required=("config.json", "model.safetensors", "tokenizer.json"),
        supports_clean_mode=True,
        license="Apache-2.0",
    ),
    MLXModel(
        id="cohere-transcribe-2-nano",
        repo="mlx-community/cohere-transcribe-2.0-nano-8bit",
        name="Cohere Transcribe 2.0 Nano",
        summary="Small and very fast, still more accurate than Parakeet on English. 14 languages.",
        languages="14 languages, including English, German, French, Spanish, Arabic, Japanese and Chinese",
        approx_bytes=int(0.55 * GB),
        files=("*.json", "*.jinja", "model*.safetensors", "alignment_tokenizer/*.json"),
        required=("config.json", "model.safetensors", "tokenizer.json"),
        supports_clean_mode=True,
        license="Apache-2.0",
    ),
    MLXModel(
        id="nemotron-unified",
        repo="mlx-community/nemotron-labs-unified-asr-0.6b-8bit",
        name="Nemotron Unified 0.6B",
        summary="Smallest download and quick to load. English and European languages.",
        languages="25 European languages",
        approx_bytes=int(0.7 * GB),
        files=("config.json", "model.safetensors", "tokenizer.model", "vocab.txt", "LICENSE.md"),
        required=("config.json", "model.safetensors"),
        license="OpenMDW-1.1",
    ),
)

_BY_ID = {model.id: model for model in MLX_MODELS}
_BY_REPO = {model.repo.casefold(): model for model in MLX_MODELS}


def find_mlx_model(value: str) -> MLXModel | None:
    """Look up a catalog model by its id or its repo id."""
    key = (value or "").strip()
    return _BY_ID.get(key.lower()) or _BY_REPO.get(key.casefold())


def mlx_model_ids() -> tuple[str, ...]:
    return tuple(model.id for model in MLX_MODELS)


__all__ = [
    "DEFAULT_MLX_MODEL",
    "MLX_MODELS",
    "MLXModel",
    "find_mlx_model",
    "mlx_model_ids",
]
