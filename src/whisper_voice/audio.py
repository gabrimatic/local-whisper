# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Audio recording functionality for Local Whisper.
"""

import threading
import time

import numpy as np
import sounddevice as sd

from .config import get_config
from .utils import log

# Opening the microphone is a call into macOS's audio server. While that server
# waits on something (a permission dialog nobody has answered, a device that
# stopped responding) the call never returns, and a recording that waits on it
# froze the whole service until a restart. The open gets this long.
MIC_OPEN_TIMEOUT_SECONDS = 8.0

MIC_NOT_RESPONDING = (
    "The microphone is not responding. macOS may be waiting for an answer to a "
    "permission dialog. Answer it, then try again."
)


class MicNotResponding(RuntimeError):
    """The audio server did not answer an open request in time."""


class Recorder:
    """Microphone audio recorder with thread-safe start/stop."""

    def __init__(self):
        self._recording = threading.Event()
        self._input_ready = threading.Event()
        self._chunks = []
        self._chunks_lock = threading.Lock()
        self._input_health_lock = threading.Lock()
        self._stream = None
        self._state_lock = threading.Lock()
        self._monitor_lock = threading.Lock()
        self._start_time = None
        self._current_rms: float = 0.0
        self._input_has_signal = False
        self._input_frames_seen = 0
        self._input_warmup_timeout = 0.45
        self._input_live_threshold = 1e-9
        self._start_retries = 2
        self._last_error_message: str | None = None
        # An open that did not answer in time keeps running in its own thread
        # until macOS returns. Until then no new open is tried: it would only
        # queue behind the stuck one.
        self._open_lock = threading.Lock()
        self._pending_open: threading.Thread | None = None

        config = get_config()
        buf_size = int(config.audio.sample_rate * config.audio.pre_buffer) if config.audio.pre_buffer > 0 else 0
        self._pre_buffer: np.ndarray = np.zeros(buf_size, dtype=np.float32)
        self._pre_buffer_pos: int = 0
        self._monitor_stream = None

    @property
    def recording(self) -> bool:
        """Whether recording is currently active."""
        return self._recording.is_set()

    @property
    def duration(self) -> float:
        """Get current recording duration in seconds."""
        if self._start_time and self._recording.is_set():
            return time.time() - self._start_time
        return 0.0

    @property
    def rms_level(self) -> float:
        """Current audio RMS level (0.0-1.0), updated each callback."""
        return self._current_rms

    @property
    def last_error_message(self) -> str | None:
        """Most recent start failure, formatted for user-facing surfaces."""
        return self._last_error_message

    def _open_pending(self) -> bool:
        with self._open_lock:
            return self._pending_open is not None and self._pending_open.is_alive()

    def _open_input_stream(self, **kwargs):
        """Open and start an input stream, waiting at most MIC_OPEN_TIMEOUT_SECONDS.

        Raises MicNotResponding when macOS does not answer in time, or while an
        earlier open is still waiting. A stream that opens after the wait gave
        up is closed in its own thread before that thread ends.
        """
        if self._open_pending():
            raise MicNotResponding(MIC_NOT_RESPONDING)
        result: dict = {}
        finished = threading.Event()

        def _work():
            stream = None
            try:
                stream = sd.InputStream(**kwargs)
                stream.start()
                result["stream"] = stream
            except Exception as e:
                result["error"] = e
            with self._open_lock:
                abandoned = result.get("abandoned", False)
                finished.set()
            if abandoned and stream is not None:
                try:
                    stream.stop()
                    stream.close()
                except Exception:
                    pass
                log("The microphone answered late; that stream was closed", "INFO")

        worker = threading.Thread(target=_work, daemon=True, name="mic-open")
        worker.start()
        if not finished.wait(MIC_OPEN_TIMEOUT_SECONDS):
            with self._open_lock:
                if not finished.is_set():
                    result["abandoned"] = True
                    self._pending_open = worker
                    raise MicNotResponding(MIC_NOT_RESPONDING)
        if "error" in result:
            raise result["error"]
        return result["stream"]

    def no_signal_error_message(self) -> str:
        """Explain all-zero input using the current macOS input device."""
        device_name = self._current_input_device_name()
        if device_name:
            if self._looks_virtual_input(device_name):
                return (
                    f"No live microphone signal from {device_name}. "
                    "Select a real input device in System Settings > Sound > Input."
                )
            return (
                f"No microphone signal from {device_name}. "
                "Check System Settings > Sound > Input and microphone permission."
            )
        return (
            "No microphone signal. Check System Settings > Sound > Input "
            "and microphone permission."
        )

    def start_monitoring(self):
        """Start the pre-recording monitor. Rebuilds a dead stream silently."""
        config = get_config()
        if config.audio.pre_buffer <= 0:
            return
        with self._monitor_lock:
            if self._monitor_stream is not None:
                try:
                    if self._monitor_stream.active:
                        return
                except Exception:
                    pass
                self._silent_close_monitor()
            try:
                self._monitor_stream = self._open_input_stream(
                    samplerate=config.audio.sample_rate,
                    channels=1,
                    dtype=np.float32,
                    callback=self._monitor_callback,
                    blocksize=512
                )
            except Exception as e:
                log(f"Monitor stream warning: {e}", "WARN")
                self._monitor_stream = None

    def stop_monitoring(self):
        """Stop the pre-recording monitor."""
        with self._monitor_lock:
            self._silent_close_monitor()

    def _silent_close_monitor(self):
        if self._monitor_stream:
            try:
                self._monitor_stream.stop()
                self._monitor_stream.close()
            except Exception:
                pass
            self._monitor_stream = None

    def heartbeat_monitoring(self):
        """Restart the monitor stream if it died."""
        config = get_config()
        if config.audio.pre_buffer <= 0:
            return
        if self.recording:
            return
        with self._monitor_lock:
            alive = False
            if self._monitor_stream is not None:
                try:
                    alive = bool(self._monitor_stream.active)
                except Exception:
                    alive = False
            if alive:
                return
            log("Audio monitor stream dead — restarting", "WARN")
            self._silent_close_monitor()
        self.start_monitoring()

    def _monitor_callback(self, data, frames, time_info, status):
        """Fill ring buffer with latest audio."""
        flat = data[:, 0]
        n = len(flat)
        buf_size = len(self._pre_buffer)
        if buf_size == 0:
            return
        if n >= buf_size:
            self._pre_buffer[:] = flat[-buf_size:]
            self._pre_buffer_pos = 0
        else:
            end = self._pre_buffer_pos + n
            if end <= buf_size:
                self._pre_buffer[self._pre_buffer_pos:end] = flat
            else:
                first = buf_size - self._pre_buffer_pos
                self._pre_buffer[self._pre_buffer_pos:] = flat[:first]
                self._pre_buffer[:n - first] = flat[first:]
            self._pre_buffer_pos = end % buf_size

    def start(self) -> bool:
        """Start recording audio from microphone."""
        config = get_config()
        with self._state_lock:
            if self._recording.is_set():
                return False
            self._last_error_message = None
            self.stop_monitoring()
            with self._chunks_lock:
                if config.audio.pre_buffer > 0 and len(self._pre_buffer) > 0:
                    # Reassemble the ring buffer in one allocation instead of
                    # np.roll + .copy (which allocates twice).
                    buf_size = len(self._pre_buffer)
                    pos = self._pre_buffer_pos
                    pre = np.empty(buf_size, dtype=np.float32)
                    pre[:buf_size - pos] = self._pre_buffer[pos:]
                    pre[buf_size - pos:] = self._pre_buffer[:pos]
                    self._chunks = [pre]
                else:
                    self._chunks = []

            last_error: Exception | None = None
            for attempt in range(1, self._start_retries + 1):
                self._reset_input_health()
                self._recording.set()
                try:
                    self._stream = self._open_input_stream(
                        samplerate=config.audio.sample_rate,
                        channels=1,
                        dtype=np.float32,
                        callback=self._callback,
                        blocksize=1024
                    )

                    if self._wait_for_live_input():
                        self._start_time = time.time()
                        return True

                    last_error = RuntimeError(self.no_signal_error_message())
                    log("Mic returned silence during warm-up; resetting audio input", "WARN")
                except MicNotResponding as e:
                    # Retrying or resetting the audio host would only queue
                    # behind the open that is still waiting.
                    last_error = e
                    self._recording.clear()
                    with self._chunks_lock:
                        self._chunks = []
                    break
                except Exception as e:
                    last_error = e
                    if attempt < self._start_retries:
                        log(f"Mic start failed; resetting audio input ({e})", "WARN")

                self._recording.clear()
                self._silent_close_stream()
                with self._chunks_lock:
                    self._chunks = []
                if attempt < self._start_retries:
                    self.reset_audio_host(close_stream=False)
                    time.sleep(0.5 * attempt)

            if last_error is None:
                last_error = RuntimeError("microphone did not become ready")
            self._last_error_message = str(last_error)
            log(f"Mic error: {self._last_error_message}", "ERR")
            self._recording.clear()
            return False

    def _current_input_device_name(self) -> str | None:
        """Return the current default input device name when PortAudio can report it."""
        try:
            default_device = getattr(getattr(sd, "default", None), "device", None)
            input_index = None
            if isinstance(default_device, (list, tuple)) and default_device:
                input_index = default_device[0]
            elif isinstance(default_device, (int, np.integer)):
                input_index = int(default_device)

            info = None
            if isinstance(input_index, int) and input_index >= 0:
                info = sd.query_devices(input_index)
            else:
                try:
                    info = sd.query_devices(kind="input")
                except TypeError:
                    info = None

            if isinstance(info, dict):
                name = str(info.get("name", "")).strip()
                return name or None
        except Exception:
            return None
        return None

    @staticmethod
    def _looks_virtual_input(device_name: str) -> bool:
        lowered = device_name.lower()
        markers = (
            "blackhole",
            "soundflower",
            "loopback",
            "background music",
            "obs",
            "zoom",
        )
        return any(marker in lowered for marker in markers)

    def stop(self) -> np.ndarray:
        """Stop recording and return audio data."""
        with self._state_lock:
            if not self._recording.is_set():
                return np.array([], dtype=np.float32)
            self._recording.clear()
            self._silent_close_stream()
            with self._chunks_lock:
                if self._chunks:
                    audio = np.concatenate(self._chunks)
                    self._chunks = []
                    return audio
                self._chunks = []
                return np.array([], dtype=np.float32)

    def reset_audio_host(self, close_stream: bool = True):
        """Reset PortAudio after macOS leaves an input device in a stale state."""
        if close_stream:
            self._silent_close_stream()
        try:
            terminate = getattr(sd, "_terminate", None)
            initialize = getattr(sd, "_initialize", None)
            if callable(terminate):
                terminate()
            if callable(initialize):
                initialize()
        except Exception as e:
            log(f"Audio input reset warning: {e}", "WARN")
        try:
            query_devices = getattr(sd, "query_devices", None) or getattr(sd, "queryDevices", None)
            if callable(query_devices):
                query_devices()
        except Exception:
            pass

    def _reset_input_health(self):
        self._input_ready.clear()
        with self._input_health_lock:
            self._input_has_signal = False
            self._input_frames_seen = 0

    def _wait_for_live_input(self) -> bool:
        if self._input_warmup_timeout <= 0:
            return True
        deadline = time.monotonic() + self._input_warmup_timeout
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                break
            self._input_ready.wait(timeout=remaining)
            with self._input_health_lock:
                if self._input_has_signal:
                    return True
                self._input_ready.clear()
        with self._input_health_lock:
            return self._input_has_signal

    def _silent_close_stream(self):
        if self._stream:
            try:
                self._stream.stop()
                self._stream.close()
            except Exception as e:
                log(f"Stream cleanup warning: {e}", "WARN")
            self._stream = None

    def _callback(self, data, frames, time_info, status):
        """Audio stream callback - accumulate chunks (thread-safe)."""
        flat = data[:, 0]
        self._current_rms = float(np.sqrt(np.mean(data ** 2)))

        with self._input_health_lock:
            self._input_frames_seen += len(flat)
            if np.any(np.abs(flat) > self._input_live_threshold):
                self._input_has_signal = True
            if self._input_has_signal or self._input_frames_seen >= 512:
                self._input_ready.set()

        # Check recording flag inside lock to prevent race with stop()
        with self._chunks_lock:
            if self._recording.is_set():
                self._chunks.append(flat.copy())
