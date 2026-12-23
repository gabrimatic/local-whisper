# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Model library engine for Local Whisper.

Runs speech-to-text models through the general MLX audio runtime, in process
and on this Mac. The catalog in ``mlx_catalog`` lists the models that were
verified; any other MLX speech model can be used by its Hugging Face repo id
or a local folder.

Model families take different options, so each call passes only the options
the loaded model declares.

Some families keep MLX state that belongs to the thread that created it, so
the model is loaded and run on one dedicated worker thread for its whole life.
The service calls in from several threads (startup, a settings switch, the
dictation pipeline, the CLI); all of them hand the work to that one thread.
"""

from __future__ import annotations

import concurrent.futures
import gc
import inspect
import os
import tempfile
import time
import wave
from pathlib import Path

import numpy as np

from ..config import get_config
from ..mlx_memory import limit_buffer_cache
from ..utils import log
from .base import TranscriptionEngine
from .mlx_catalog import find_mlx_model
from .status import engine_model_spec, mark_engine_model_warmed

# Families that split long recordings themselves. Anything else gets short
# segments from the pipeline, which is always safe.
_LONG_AUDIO_FAMILIES = frozenset({"whisper", "fluid_speech", "parakeet", "nemotron_asr", "cohere_asr_v2"})
_MAX_HINT_CHARS = 800


def _quick_duration(path: str) -> float | None:
    try:
        with wave.open(path, "rb") as source:
            rate = source.getframerate()
            return source.getnframes() / float(rate) if rate > 0 else None
    except Exception:
        return None


class MLXEngine(TranscriptionEngine):
    """Transcription through a model from the MLX model library."""

    _LEAK_LOG_THRESHOLD = 2

    def __init__(self):
        self._model = None
        self._family = ""
        self._label = "Model library"
        self._model_setting = ""
        self._generate_params: frozenset[str] = frozenset()
        self._leaked_workers = 0
        self._worker: concurrent.futures.ThreadPoolExecutor | None = None
        self.last_error = ""

    # ------------------------------------------------------------------
    # The model's own thread
    # ------------------------------------------------------------------

    def _ensure_worker(self) -> concurrent.futures.ThreadPoolExecutor:
        if self._worker is None:
            self._worker = concurrent.futures.ThreadPoolExecutor(
                max_workers=1, thread_name_prefix="mlx-model"
            )
        return self._worker

    def _drop_worker(self) -> None:
        """Let go of the worker thread without waiting for it."""
        worker, self._worker = self._worker, None
        if worker is not None:
            worker.shutdown(wait=False, cancel_futures=True)

    def _on_worker(self, fn, *args, timeout: float | None = None, **kwargs):
        """Run fn on the model's thread and return its result."""
        future = self._ensure_worker().submit(fn, *args, **kwargs)
        return future.result(timeout=timeout)

    @property
    def name(self) -> str:
        return self._label

    @property
    def supports_long_audio(self) -> bool:
        return self._family in _LONG_AUDIO_FAMILIES

    @property
    def hallucination_prone(self) -> bool:
        return self._family == "whisper"

    # ------------------------------------------------------------------
    # Lifecycle
    # ------------------------------------------------------------------

    def start(self) -> bool:
        cfg = get_config().mlx
        self._model_setting = str(cfg.model)
        try:
            spec = engine_model_spec("mlx", self._model_setting)
        except ValueError as exc:
            return self._fail(str(exc))
        if spec is None:
            return self._fail("The model library has no model selected.")
        self._label = spec.label
        path = spec.load_path
        if path is None:
            return self._fail(f"{spec.label} is not on this Mac yet.")

        log(f"Loading {spec.label} ({path})...", "INFO")
        limit_buffer_cache()
        started = time.monotonic()
        # Some model families print a progress bar for every request.
        os.environ.setdefault("TQDM_DISABLE", "1")
        # A fresh thread for a fresh model: nothing of a previous one lingers.
        self._drop_worker()
        try:
            self._on_worker(self._load, str(path))
        except ImportError:
            return self._fail("The MLX audio runtime is not installed. Run: wh doctor --fix")
        except Exception as exc:
            return self._fail(f"{spec.label} could not be loaded: {exc}")
        log(f"{spec.label} loaded in {time.monotonic() - started:.1f}s", "INFO")

        problem = self._language_problem(cfg)
        if problem:
            self._release_model()
            return self._fail(problem)

        try:
            self._on_worker(self._warm_up)
            mark_engine_model_warmed("mlx", self._model_setting)
        except Exception as exc:
            log(f"{spec.label} warm-up failed (first result will be slower): {exc}", "WARN")

        self.last_error = ""
        log(f"{spec.label} ready", "OK")
        return True

    def _load(self, path: str) -> None:
        """Load the model. Runs on the model's thread."""
        from mlx_audio.stt.utils import load_model

        # A local folder: nothing is fetched while loading.
        model = load_model(path)
        module = type(model).__module__.split(".")
        self._family = module[-2] if len(module) >= 2 else ""
        try:
            self._generate_params = frozenset(inspect.signature(model.generate).parameters)
        except (TypeError, ValueError, AttributeError):
            self._generate_params = frozenset()
        self._model = model

    def _release_model(self) -> None:
        """Drop the model on its own thread, then the thread."""
        if self._worker is not None and self._model is not None:
            try:
                self._on_worker(self._clear_on_worker, timeout=10)
            except Exception:
                pass
        self._model = None
        self._drop_worker()

    def _clear_on_worker(self) -> None:
        self._model = None
        self._clear_runtime_cache()

    def _fail(self, message: str) -> bool:
        self.last_error = message
        self._model = None
        self._drop_worker()
        log(message, "ERR")
        return False

    def _language_problem(self, cfg) -> str | None:
        catalog = find_mlx_model(self._model_setting)
        language = str(cfg.language or "auto").strip().lower()
        if catalog is not None and catalog.needs_language and language in ("", "auto"):
            return f"{catalog.name} cannot detect the language. Choose one in Settings."
        return None

    def _warm_up(self) -> None:
        """Run half a second of silence so the first real request is fast."""
        samples = np.zeros(8000, dtype=np.int16)
        with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as handle:
            path = handle.name
        try:
            with wave.open(path, "wb") as out:
                out.setnchannels(1)
                out.setsampwidth(2)
                out.setframerate(16000)
                out.writeframes(samples.tobytes())
            self._model.generate(path, **self._options(None))
        finally:
            try:
                os.unlink(path)
            except OSError:
                pass

    def running(self) -> bool:
        return self._model is not None

    def unload(self) -> None:
        if self._model is not None:
            self._release_model()
            log(f"{self._label} unloaded (idle)", "INFO")
        self._leaked_workers = 0

    def close(self) -> None:
        self._release_model()
        self._leaked_workers = 0

    # ------------------------------------------------------------------
    # Transcription
    # ------------------------------------------------------------------

    def transcribe(self, path: Path) -> tuple[str | None, str | None]:
        return self._transcribe(path, None)

    def transcribe_with_context(
        self,
        path: Path,
        context: str | None,
    ) -> tuple[str | None, str | None]:
        return self._transcribe(path, context)

    def _options(self, hints: str | None) -> dict:
        """Options for this model family, limited to what the model accepts."""
        cfg = get_config().mlx
        language = str(cfg.language or "auto").strip().lower()
        # Whisper prints a progress bar for verbose=False and nothing for None,
        # so the flag is only set for the other families.
        wanted: dict = {} if self._family == "whisper" else {"verbose": False}
        if language and language != "auto":
            wanted["language"] = language
        if self._family == "fluid_speech":
            wanted["clean_mode"] = bool(cfg.clean_mode)
            wanted["chunk_duration"] = 120.0
            wanted["overlap_duration"] = 15.0
        elif self._family == "whisper":
            # Carrying text from one window into the next is what makes
            # Whisper repeat itself on dictation-length audio.
            wanted["condition_on_previous_text"] = False
            if hints:
                wanted["initial_prompt"] = hints[:_MAX_HINT_CHARS]
        elif self._family == "parakeet":
            wanted["chunk_duration"] = 120.0
            wanted["overlap_duration"] = 15.0
        elif self._family == "cohere_asr_v2":
            # "clean" drops fillers and false starts, like Fluid's clean mode.
            wanted["transcript_mode"] = "clean" if cfg.clean_mode else "verbatim"
        if not self._generate_params:
            return {key: value for key, value in wanted.items() if key == "language"}
        accepts_any = "kwargs" in self._generate_params
        return {
            key: value
            for key, value in wanted.items()
            if key in self._generate_params or (accepts_any and key == "language")
        }

    def _transcribe(self, path: Path, hints: str | None) -> tuple[str | None, str | None]:
        if self._model is None:
            return None, "Model not loaded"
        started = time.monotonic()
        try:
            timeout = int(get_config().mlx.timeout or 0)
            text, error = self._invoke(str(path), self._options(hints), timeout)
            if error:
                return None, error
            if not text:
                return None, "Empty transcription"
            self._leaked_workers = 0
            duration = _quick_duration(str(path))
            elapsed = time.monotonic() - started
            if duration:
                log(f"{self._label}: {elapsed:.2f}s for {duration:.1f}s audio", "INFO")
            else:
                log(f"{self._label}: {elapsed:.2f}s", "INFO")
            return text, None
        except Exception as exc:
            return None, str(exc)

    def _invoke(self, path: str, options: dict, timeout: int):
        try:
            result = self._on_worker(
                self._generate, path, options, timeout=timeout if timeout > 0 else None
            )
        except concurrent.futures.TimeoutError:
            # The model thread is still busy and cannot be interrupted. Leave
            # it behind; the next load starts a new thread and a new model.
            self._model = None
            self._drop_worker()
            self._leaked_workers += 1
            if self._leaked_workers >= self._LEAK_LOG_THRESHOLD:
                log(f"{self._label}: {self._leaked_workers} abandoned workers; reload pending", "WARN")
            return "", f"Transcription timed out after {timeout}s"
        text = getattr(result, "text", result if isinstance(result, str) else "")
        return str(text or "").strip(), None

    def _generate(self, path: str, options: dict):
        """Run one transcription. Runs on the model's thread."""
        try:
            return self._model.generate(path, **options)
        finally:
            self._clear_runtime_cache()

    def _clear_runtime_cache(self) -> None:
        gc.collect()
        try:
            import mlx.core as mx

            mx.clear_cache()
        except Exception:
            pass


__all__ = ["MLXEngine"]
