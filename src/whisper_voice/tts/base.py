# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Abstract base class for TTS providers."""

import threading
from abc import ABC, abstractmethod
from collections.abc import Callable

from ..config.schema import DEFAULT_TTS_VOICE


class TTSError(RuntimeError):
    """Speech could not be produced. The message is a sentence a user can act on."""


class TTSProvider(ABC):
    @property
    @abstractmethod
    def name(self) -> str: ...

    @abstractmethod
    def start(self) -> bool:
        """Initialize the provider. Returns True if ready."""
        ...

    @abstractmethod
    def running(self) -> bool:
        """Returns True if the provider is available."""
        ...

    @abstractmethod
    def speak(self, text: str, stop_event: threading.Event,
              speaker: str = DEFAULT_TTS_VOICE,
              on_playback_start: Callable | None = None,
              speed: float = 1.0) -> None:
        """
        Synthesize and play text. Blocks until done or stop_event is set.

        on_playback_start is called (once) right before the first audio chunk
        starts playing, so callers can update the UI from "Generating..." to
        "Speaking..." at the correct moment.

        Raises TTSError when synthesis or playback fails. Returns quietly
        when stop_event stops it.
        """
        ...

    def render(self, text: str, stop_event: threading.Event,
               speaker: str = DEFAULT_TTS_VOICE,
               speed: float = 1.0):
        """Synthesize text without playing it.

        Returns ``(audio, sample_rate)``: mono float32 samples in -1..1, or
        None when stop_event stopped it. Raises TTSError on failure.
        """
        raise TTSError(f"{self.name} cannot write speech to a file.")

    @abstractmethod
    def refresh(self, model_id: str) -> None:
        """Reload model if the model_id changed."""
        ...

    def ensure_loaded(self, model_id: str) -> bool:
        """Eagerly load weights so the first speak() is instant.

        Default is a no-op — providers that lazy-load override this so the
        Settings panel can surface a real progress bar when the user flips
        TTS on instead of stalling the first ⌥T press.
        """
        return True

    @abstractmethod
    def close(self) -> None:
        """Release resources."""
        ...
