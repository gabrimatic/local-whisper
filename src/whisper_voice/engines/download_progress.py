# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Progress reporting for model downloads and loads.

Streams `download_progress` IPC messages so Settings can show an inline bar
with real bytes, speed and time left under the card that started the work,
instead of a modal "loading" dialogue.

Phases:
  preparing    asking the server what is missing
  downloading  bytes are moving; cancelable
  warming      the model is loading into memory
  ready / error / canceled   terminal
"""

from collections.abc import Callable

from .model_store import DownloadProgress


class ProgressReporter:
    """Sends the state of one download target to the UI.

    Lifecycle:
      reporter = ProgressReporter("qwen3_asr", ipc_send)
      reporter.phase("preparing")
      reporter.bytes(progress)            # called by the downloader
      reporter.phase("warming")
      reporter.finish()                   # 'ready'
      reporter.finish(error="...")        # 'error'
      reporter.finish(error="...", phase="canceled")
    """

    def __init__(self, target_id: str, ipc_send: Callable[[dict], None]):
        self._target_id = target_id
        self._ipc_send = ipc_send
        self._phase = "preparing"
        self._kind = "download"
        self._done = 0
        self._total = 0
        self._speed = 0.0
        self._eta: int | None = None
        self._finished = False
        # False for downloads another program runs for us and that cannot be stopped.
        self._can_cancel = True

    def phase(self, phase: str, *, kind: str | None = None) -> None:
        self._phase = phase
        if kind is not None:
            self._kind = kind
        if phase != "downloading":
            self._speed = 0.0
            self._eta = None
        self._emit()

    def bytes(self, progress: DownloadProgress) -> None:
        self._phase = "downloading"
        self._kind = "download"
        self._done = progress.done_bytes
        self._total = progress.total_bytes
        self._speed = progress.speed_bps
        self._eta = progress.eta_seconds
        self._emit()

    def fraction(self, fraction: float, completed: int = 0, total: int = 0) -> None:
        """Progress of a download that macOS runs for us (not cancelable)."""
        self._phase = "downloading"
        self._kind = "download"
        self._can_cancel = False
        if total > 0:
            self._done, self._total = int(completed), int(total)
        else:
            # No byte counts: express the fraction on a fixed scale.
            self._done, self._total = int(max(0.0, min(1.0, fraction)) * 1000), 1000
        self._emit()

    def finish(self, error: str | None = None, phase: str | None = None) -> None:
        if self._finished:
            return
        self._finished = True
        if phase is not None:
            self._phase = phase
        elif error is not None:
            self._phase = "error"
        else:
            self._phase = "ready"
        self._speed = 0.0
        self._eta = None
        self._emit(error=error)

    def _emit(self, error: str | None = None) -> None:
        percent = min(1.0, self._done / self._total) if self._total > 0 else 0.0
        message = {
            "type": "download_progress",
            "target": self._target_id,
            "bytes": self._done,
            "total": self._total,
            "percent": percent,
            "phase": self._phase,
            "kind": self._kind,
            "speed_bps": self._speed,
            "eta_seconds": self._eta,
            # Only the byte transfer can be stopped; loading into memory cannot.
            "cancelable": self._can_cancel and self._phase in ("preparing", "downloading"),
        }
        if error:
            message["error"] = error
        try:
            self._ipc_send(message)
        except Exception:
            pass


__all__ = ["ProgressReporter"]
