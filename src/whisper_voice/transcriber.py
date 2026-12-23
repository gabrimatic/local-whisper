# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Transcription module for Local Whisper.

This module provides a unified interface to transcription engines.
The engine is selected based on the [transcription] configuration.

Supported engines:
- parakeet_v3: On-device multilingual MLX transcription (default)
- qwen3_asr: On-device MLX transcription via Qwen3-ASR 1.7B or 0.6B
- mlx: More on-device models (Fluid Speech Pro, Whisper large-v3 turbo)
- apple_speech: Apple-managed on-device SpeechTranscriber
- whisperkit: Local WhisperKit server
- remote: A model hosted on a cloud service or another machine

Usage:
    from whisper_voice.transcriber import Transcriber

    t = Transcriber()
    if t.start():
        text, error = t.transcribe(path)
    t.close()
"""

from pathlib import Path

from .config import get_config
from .engines import (
    EngineCapability,
    TranscriptionEngine,
    create_engine,
    supports_engine_capability,
)
from .engines.base import ContextualPromptingEngine
from .engines.context import build_term_list, build_vocabulary_context
from .engines.mlx_catalog import find_mlx_model
from .engines.model_store import DownloadCanceled
from .engines.qwen3_models import qwen3_model_supports_contextual_prompting
from .engines.status import ensure_engine_model_cached
from .utils import log


class Transcriber:
    """
    Unified transcription interface.

    Wraps the configured engine and provides a consistent API.
    """

    def __init__(self, engine_id: str = None):
        if engine_id is None:
            engine_id = get_config().transcription.engine
        self._engine_id = engine_id
        # Why the last start() failed, in words fit for the UI ("" if unknown).
        self.last_error = ""
        # True when the last start() stopped because its download was canceled.
        self.canceled = False
        try:
            self._engine: TranscriptionEngine = create_engine(engine_id)
            log(f"Transcription engine: {self._engine.name}", "INFO")
        except ValueError as e:
            log(f"Failed to create transcription engine '{engine_id}': {e}", "ERR")
            raise

    def start(self, *, allow_download: bool = True, cancel_event=None, on_progress=None) -> bool:
        """Make sure the model is on disk, then load the engine.

        ``on_progress`` receives download progress when the model has to be
        fetched first; ``cancel_event`` stops that download. With
        ``allow_download=False`` a missing model is an error instead of a
        download, for callers that must not start one (a dictation in
        progress, a rollback).
        """
        self.last_error = ""
        self.canceled = False
        try:
            if allow_download:
                ensure_engine_model_cached(
                    self._engine_id,
                    cancel_event=cancel_event,
                    on_progress=on_progress,
                )
        except DownloadCanceled:
            self.canceled = True
            self.last_error = "Download canceled."
            return False
        except Exception as e:
            self.last_error = str(e)
            log(f"Failed to prepare {self._engine.name} model: {e}", "ERR")
            return False
        ok = self._engine.start()
        if not ok:
            self.last_error = str(getattr(self._engine, "last_error", "") or "")
        return ok

    def running(self) -> bool:
        """Check if the engine is ready to accept transcription requests."""
        return self._engine.running()

    def _vocabulary_context(self) -> str | None:
        """Vocabulary hints for engines and models that accept them."""
        if not (
            supports_engine_capability(self._engine_id, EngineCapability.CONTEXTUAL_PROMPTING)
            and isinstance(self._engine, ContextualPromptingEngine)
        ):
            return None
        config = get_config()
        replacements = getattr(config, "replacements", None)
        if not bool(getattr(replacements, "enabled", False)):
            return None
        rules = getattr(replacements, "rules", {})

        if self._engine_id == "qwen3_asr":
            qwen_config = getattr(config, "qwen3_asr", None)
            if not bool(getattr(qwen_config, "use_vocabulary", True)):
                return None
            if not qwen3_model_supports_contextual_prompting(str(getattr(qwen_config, "model", ""))):
                return None
            vocabulary_context = build_vocabulary_context(rules)
            if vocabulary_context.truncated:
                log(
                    "Qwen3-ASR vocabulary context limited to "
                    f"{vocabulary_context.included_rules}/"
                    f"{vocabulary_context.eligible_rules} rules",
                    "WARN",
                )
            return vocabulary_context.text

        if self._engine_id == "mlx":
            mlx_config = getattr(config, "mlx", None)
            if not bool(getattr(mlx_config, "use_vocabulary", True)):
                return None
            model = find_mlx_model(str(getattr(mlx_config, "model", "")))
            if model is None or not model.supports_hints:
                return None
            terms = build_term_list(rules)
            return terms or None
        return None

    def transcribe(self, path: Path | str) -> tuple[str | None, str | None]:
        """
        Transcribe an audio file.

        Args:
            path: Path to the audio file to transcribe.

        Returns:
            Tuple of (text, error_message).
            On success, error_message is None.
            On error, text is None and error_message describes the failure.
        """
        normalized_path = Path(path)
        context = self._vocabulary_context()
        if context is not None:
            return self._engine.transcribe_with_context(normalized_path, context)
        return self._engine.transcribe(normalized_path)

    def unload(self) -> None:
        """Release engine model from RAM. Call start() to reload."""
        if hasattr(self._engine, 'unload'):
            self._engine.unload()

    def ensure_loaded(self) -> bool:
        """Reload engine if it was unloaded. Returns True if ready."""
        if self._engine.running():
            return True
        log("Reloading transcription engine...", "INFO")
        return self.start(allow_download=False)

    def reload(self) -> bool:
        """Force close + start. Use after an abandoned transcription to reset MLX state."""
        log(f"Forcing {self._engine.name} reload after pipeline abandonment", "WARN")
        try:
            self._engine.close()
        except Exception as e:
            log(f"Close during reload failed: {e}", "WARN")
        return self.start(allow_download=False)

    def close(self) -> None:
        """Release all engine resources."""
        self._engine.close()

    @property
    def supports_long_audio(self) -> bool:
        """Whether the engine handles audio >28s natively without chunking."""
        return self._engine.supports_long_audio

    @property
    def name(self) -> str:
        """Human-readable name of the active engine."""
        return self._engine.name

    @property
    def hallucination_prone(self) -> bool:
        """True for Whisper-family decoders, which invent stock phrases on silence."""
        from .utils import hallucination_filter_applies

        return hallucination_filter_applies(self._engine_id) or bool(
            getattr(self._engine, "hallucination_prone", False)
        )

    @property
    def engine_id(self) -> str:
        """Registry id of the wrapped engine."""
        return self._engine_id
