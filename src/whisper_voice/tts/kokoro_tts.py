# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Kokoro TTS provider via mlx-audio (Apple Silicon, fully offline)."""

import gc
import json
import queue
import re
import threading
from collections.abc import Callable
from pathlib import Path

import numpy as np
import sounddevice as sd

from ..config.schema import DEFAULT_TTS_VOICE, parse_tts_speed
from ..mlx_memory import limit_buffer_cache
from ..utils import log
from .base import TTSError, TTSProvider
from .voices import VoiceError, check_voice, voices_in_folder

_MAX_CHARS = 2000
# Playback runs at 48 kHz (Kokoro's 24 kHz upsampled 2x) to match common
# output devices. Rendered files keep Kokoro's native 24 kHz.
_SAMPLE_RATE = 48000
RENDER_SAMPLE_RATE = 24000


class KokoroTTSProvider(TTSProvider):
    """
    Kokoro-82M TTS via mlx-audio. Runs in-process on Apple Silicon.

    The model is loaded lazily, always from its folder on disk, and kept in
    memory. Downloading it is the caller's job (the shared downloader runs
    before ensure_loaded); this provider never touches the network.

    The Phonon and Ming-3.0 providers below reuse all of this and only change
    how their model is opened and where their voices come from.
    """

    provider_id = "kokoro"
    display_name = "Kokoro"
    label = "Kokoro voice"
    supports_speed = True

    def _open_model(self, paths: list[Path]):
        return _KokoroModel.load(str(paths[0]))

    def _voices_from(self, paths: list[Path]) -> list[str]:
        return voices_in_folder(paths[0])

    def __init__(self) -> None:
        self._model_id: str = ""
        self._model = None
        self._voices: list[str] = []
        self._lock = threading.Lock()
        self._speak_lock = threading.Lock()
        # Separate lock for the actual model load. Held across the expensive
        # from_pretrained() call so only one thread pays the download cost.
        self._load_lock = threading.Lock()
        # Why the last load failed, as a sentence the user can act on.
        self.last_error: str = ""

    @property
    def name(self) -> str:
        return self.display_name

    def start(self) -> bool:
        return True

    def running(self) -> bool:
        return True

    def ensure_loaded(self, model_id: str) -> bool:
        """Force a synchronous load from disk. Safe to call repeatedly."""
        return self._load_model(model_id)

    def refresh(self, model_id: str) -> None:
        """Unload model if model_id changed so it is reloaded on next speak()."""
        released = False
        with self._lock:
            if model_id != self._model_id:
                self._release_model_locked()
                self._model_id = model_id
                released = True
        if released:
            _clear_runtime_cache()

    def _load_model(self, model_id: str) -> bool:
        """Load model lazily (thread-safe). Returns True on success.

        The load lock serializes concurrent callers so two threads never pay the
        download/load cost in parallel. Once one thread finishes, other waiters
        see the cached model and return immediately.
        """
        with self._load_lock:
            with self._lock:
                if self._model is not None and self._model_id == model_id:
                    return True
            # Load from the folder on disk, never by repo id: a repo id makes
            # every load ask Hugging Face and can fill a second cache.
            # Downloads happen before this, through the shared downloader.
            try:
                from ..engines.status import tts_model_specs

                paths = [spec.load_path for spec in tts_model_specs(self.provider_id, model_id)]
            except ValueError as e:
                self.last_error = f"The {self.display_name} model setting is not usable: {e}"
                log(self.last_error, "ERR")
                return False
            if any(path is None for path in paths):
                self.last_error = (
                    f"The {self.label} is not on this Mac yet. "
                    f"Download it with: wh models download {self.provider_id}"
                )
                log(self.last_error, "ERR")
                return False
            try:
                log(f"Loading {self.display_name} model: {model_id}...", "INFO")
                limit_buffer_cache()
                model = self._open_model(paths)
                voices = self._voices_from(paths)
                with self._lock:
                    if self._model is not None and self._model_id != model_id:
                        self._release_model_locked()
                    self._model = model
                    self._model_id = model_id
                    self._voices = voices
                self.last_error = ""
                log(f"{self.display_name} model loaded", "OK")
                return True
            except ImportError as e:
                self.last_error = f"The {self.display_name} runtime is not installed ({e.name}). Repair the install with: wh doctor --fix"
                log(self.last_error, "ERR")
                return False
            except Exception as e:
                self.last_error = f"The {self.display_name} model could not load: {e}"
                log(self.last_error, "ERR")
                return False

    def _ready_model(self, speaker: str, speed: float):
        """Load the model and check the voice and speed. Returns the model."""
        try:
            parse_tts_speed(speed)
        except ValueError as e:
            raise TTSError(str(e)) from None
        with self._lock:
            model_id = self._model_id
        if not self.supports_speed and float(speed) != 1.0:
            raise TTSError(
                f"{self.display_name} has no speed setting. Use speed 1.0, or the Kokoro voice model for another speed."
            )
        if not self._load_model(model_id):
            raise TTSError(self.last_error or f"The {self.display_name} model could not load.")
        with self._lock:
            model = self._model
            voices = list(self._voices)
        if model is None:
            raise TTSError(f"The {self.display_name} model was unloaded. Try again.")
        # With no voice list read from disk, the model names a missing voice
        # file itself when it is asked to speak.
        if voices or not speaker:
            try:
                check_voice(speaker, voices)
            except VoiceError as e:
                raise TTSError(str(e)) from None
        return model

    def speak(
        self,
        text: str,
        stop_event: threading.Event,
        speaker: str = DEFAULT_TTS_VOICE,
        on_playback_start: Callable | None = None,
        speed: float = 1.0,
    ) -> None:
        if not text.strip():
            return

        model = self._ready_model(speaker, speed)

        with self._speak_lock:
            try:
                chunks = _split_text(text, _MAX_CHARS)
                first_chunk = True
                played = False
                for chunk in chunks:
                    if stop_event.is_set():
                        return
                    played = _synthesize_and_play(
                        model, chunk, speaker, stop_event,
                        on_playback_start=on_playback_start if first_chunk else None,
                        speed=speed,
                    ) or played
                    first_chunk = False
                if not played and not stop_event.is_set():
                    raise TTSError("The text produced no speech. Check that it contains words.")
            finally:
                _clear_runtime_cache()

    def render(
        self,
        text: str,
        stop_event: threading.Event,
        speaker: str = DEFAULT_TTS_VOICE,
        speed: float = 1.0,
    ):
        """Synthesize to memory at RENDER_SAMPLE_RATE without playing."""
        if not text.strip():
            raise TTSError("There is no text to speak.")

        model = self._ready_model(speaker, speed)

        # Share the speak lock: Kokoro streaming is not safe to run twice
        # at once on one model. Keep checking stop while waiting for it.
        while not self._speak_lock.acquire(timeout=0.1):
            if stop_event.is_set():
                return None
        try:
            pieces: list[np.ndarray] = []
            for chunk in _split_text(text, _MAX_CHARS):
                for audio in model.generate_stream(
                    chunk, voice=speaker, speed=speed, sample_rate=RENDER_SAMPLE_RATE
                ):
                    # Written files are always 24 kHz, whatever the model's own rate.
                    if stop_event.is_set():
                        return None
                    audio = np.asarray(audio, dtype=np.float32).reshape(-1)
                    if audio.size:
                        pieces.append(audio)
            if stop_event.is_set():
                return None
            if not pieces:
                raise TTSError("The text produced no speech. Check that it contains words.")
            return np.concatenate(pieces), RENDER_SAMPLE_RATE
        except TTSError:
            raise
        except Exception as e:
            log(f"{self.display_name} synthesis error: {e}", "ERR")
            raise TTSError(f"Speech synthesis failed: {e}") from e
        finally:
            self._speak_lock.release()
            _clear_runtime_cache()

    def unload(self) -> None:
        """Release model from RAM. Will lazy-reload on next speak()."""
        with self._lock:
            self._release_model_locked()
        _clear_runtime_cache()
        log(f"{self.display_name} model unloaded (idle)", "INFO")

    def close(self) -> None:
        sd.stop()
        with self._lock:
            self._release_model_locked()
            self._model_id = ""
        _clear_runtime_cache()

    def _release_model_locked(self) -> None:
        if self._model is None:
            return
        try:
            self._model.close()
        except Exception:
            pass
        self._model = None
        self._voices = []


def _clear_runtime_cache() -> None:
    gc.collect()
    try:
        import mlx.core as mx

        mx.clear_cache()
    except Exception:
        pass


# ---------------------------------------------------------------------------
# Internal helpers
# ---------------------------------------------------------------------------

class _KokoroModel:
    """Kokoro-82M from mlx-audio, streamed as float32 numpy chunks."""

    _NATIVE_RATE = 24000
    playback_rate = _SAMPLE_RATE

    def __init__(self, model, path: str) -> None:
        self._model = model
        self._voices_dir = Path(path) / "voices"

    @classmethod
    def load(cls, path: str) -> "_KokoroModel":
        from mlx_audio.tts.utils import load_model

        return cls(load_model(path, model_type="kokoro"), path)

    def generate_stream(self, text: str, voice: str, speed: float, sample_rate: int):
        """Yield audio for ``text``; 48 kHz is the 24 kHz output upsampled 2x."""
        # The voice is passed as its file on disk: by name, mlx-audio would
        # download a voice that is missing here.
        voice_file = self._voices_dir / f"{voice}.safetensors"
        if not voice_file.is_file():
            raise FileNotFoundError(f"The voice file for '{voice}' is not in {self._voices_dir}.")
        # The first letter of a Kokoro voice is its language (af_heart is
        # American English), which picks the text-to-phoneme rules.
        for result in self._model.generate(
            text, voice=str(voice_file), speed=speed, lang_code=voice[:1] or "a"
        ):
            audio = np.asarray(result.audio, dtype=np.float32).reshape(-1)
            if audio.size and sample_rate == 2 * self._NATIVE_RATE:
                audio = _resample_2x(audio)
            yield audio

    def close(self) -> None:
        self._model = None


class _PhononModel:
    """Phonon from Gradium's own runtime (ptts), streamed as float32 chunks.

    Loaded from folders on disk only: the runtime never downloads anything
    for a local path, and voices come from the local voice catalog.
    """

    _NATIVE_RATE = 24000
    playback_rate = _SAMPLE_RATE

    def __init__(self, tts) -> None:
        self._tts = tts

    @classmethod
    def load(cls, model_dir: Path, voices_dir: Path) -> "_PhononModel":
        import ptts

        return cls(ptts.TTS(str(model_dir), lang="en", quant="q8", voice_catalog=str(voices_dir)))

    def generate_stream(self, text: str, voice: str, speed: float, sample_rate: int):
        with self._tts.stream(text, voice=voice) as audio:
            for pcm in audio:
                chunk = np.asarray(pcm, dtype=np.float32).reshape(-1)
                if chunk.size and sample_rate == 2 * self._NATIVE_RATE:
                    chunk = _resample_2x(chunk)
                yield chunk

    def close(self) -> None:
        self._tts = None


class _MingModel:
    """Ming-3.0 TTS 0.5B from mlx-audio.

    The model returns a whole passage at once, so text is fed a few
    sentences at a time and each piece plays while the next is made.
    """

    _NATIVE_RATE = 44100
    playback_rate = _NATIVE_RATE
    _PIECE_CHARS = 240

    def __init__(self, model) -> None:
        self._model = model

    @classmethod
    def load(cls, path: Path) -> "_MingModel":
        from mlx_audio.tts.utils import load_model

        return cls(load_model(str(path), model_type="dense"))

    def generate_stream(self, text: str, voice: str, speed: float, sample_rate: int):
        for piece in _sentence_groups(text, self._PIECE_CHARS):
            for result in self._model.generate(piece, voice=voice):
                chunk = np.asarray(result.audio, dtype=np.float32).reshape(-1)
                if chunk.size and sample_rate != self._NATIVE_RATE:
                    from scipy.signal import resample_poly

                    chunk = resample_poly(chunk, sample_rate, self._NATIVE_RATE).astype(np.float32)
                yield chunk

    def close(self) -> None:
        self._model = None


_SENTENCE_END = re.compile(r"(?<=[.!?…。！？])\s+")


def _sentence_groups(text: str, limit: int) -> list[str]:
    """Whole sentences joined up to about ``limit`` characters per piece."""
    pieces: list[str] = []
    current = ""
    for sentence in _SENTENCE_END.split(text.strip()):
        sentence = sentence.strip()
        if not sentence:
            continue
        if current and len(current) + 1 + len(sentence) > limit:
            pieces.append(current)
            current = sentence
        else:
            current = f"{current} {sentence}".strip()
    if current:
        pieces.append(current)
    return pieces


def _resample_2x(audio: np.ndarray) -> np.ndarray:
    """Upsample by exactly 2x with FFT zero-padding (band-limited, numpy only)."""
    spectrum = np.fft.rfft(audio)
    out_len = len(audio) * 2
    padded = np.zeros(out_len // 2 + 1, dtype=spectrum.dtype)
    padded[: len(spectrum)] = spectrum
    return np.fft.irfft(padded, n=out_len).astype(np.float32) * 2.0


def _synthesize_and_play(
    model,
    text: str,
    voice: str,
    stop_event: threading.Event,
    on_playback_start: Callable | None = None,
    speed: float = 1.0,
) -> bool:
    """Synthesize and play one piece of text. Returns True if audio played.

    Raises TTSError when synthesis or playback fails.
    """
    rate = getattr(model, "playback_rate", _SAMPLE_RATE)
    audio_q: queue.Queue[np.ndarray | None] = queue.Queue()
    first_chunk_ready = threading.Event()
    finished = threading.Event()
    errors: list[Exception] = []

    def _produce() -> None:
        try:
            for audio in model.generate_stream(text, voice=voice, speed=speed, sample_rate=rate):
                if stop_event.is_set():
                    return
                audio = np.asarray(audio, dtype=np.float32)
                if audio.ndim > 1:
                    audio = audio.flatten()
                if len(audio) > 0:
                    audio_q.put(audio)
                    first_chunk_ready.set()
        except Exception as e:
            log(f"Kokoro synthesis error: {e}", "ERR")
            errors.append(e)
        finally:
            audio_q.put(None)
            first_chunk_ready.set()

    producer = threading.Thread(target=_produce, daemon=True)
    producer.start()

    # Wait for at least one chunk before opening the audio stream.
    first_chunk_ready.wait()
    if stop_event.is_set():
        producer.join(timeout=2.0)
        return False
    if errors:
        producer.join(timeout=2.0)
        raise TTSError(f"Speech synthesis failed: {errors[0]}")

    playback_started = False
    playback_error: Exception | None = None
    write_size = rate // 10  # 100ms pieces

    try:
        with sd.OutputStream(samplerate=rate, channels=1, dtype="float32") as stream:
            while not finished.is_set():
                if stop_event.is_set():
                    break
                try:
                    chunk = audio_q.get(timeout=0.05)
                except queue.Empty:
                    continue
                if chunk is None:
                    finished.set()
                    break

                if not playback_started:
                    playback_started = True
                    if on_playback_start is not None:
                        try:
                            on_playback_start()
                        except Exception:
                            pass

                for i in range(0, len(chunk), write_size):
                    if stop_event.is_set():
                        break
                    piece = chunk[i : i + write_size]
                    stream.write(piece.reshape(-1, 1))
    except Exception as e:
        log(f"Kokoro playback error: {e}", "ERR")
        playback_error = e

    producer.join(timeout=2.0)
    if playback_error is not None:
        raise TTSError(f"Could not play the audio: {playback_error}")
    if errors and not stop_event.is_set():
        raise TTSError(f"Speech synthesis failed: {errors[0]}")
    return playback_started


def _split_text(text: str, max_chars: int) -> list[str]:
    if len(text) <= max_chars:
        return [text]

    paragraphs = text.split("\n\n")
    chunks: list[str] = []
    current: list[str] = []
    current_len = 0

    for para in paragraphs:
        if current and current_len + len(para) > max_chars:
            chunks.append("\n\n".join(current))
            current, current_len = [para], len(para)
        else:
            current.append(para)
            current_len += len(para)

    if current:
        chunks.append("\n\n".join(current))

    return chunks


# ---------------------------------------------------------------------------
# Phonon and Ming-3.0: same playback and rendering, different models
# ---------------------------------------------------------------------------

class PhononTTSProvider(KokoroTTSProvider):
    """Phonon 31M (Gradium, Apache 2.0): English, very fast, light on memory."""

    provider_id = "phonon"
    display_name = "Phonon"
    label = "Phonon voice"
    supports_speed = False

    def _open_model(self, paths: list[Path]):
        return _PhononModel.load(paths[0], paths[1])

    def _voices_from(self, paths: list[Path]) -> list[str]:
        return phonon_voices_in(paths[1])


class MingTTSProvider(KokoroTTSProvider):
    """Ming-3.0 TTS 0.5B (inclusionAI, MIT): the most natural voice here."""

    provider_id = "ming"
    display_name = "Ming-3.0"
    label = "Ming-3.0 voice"
    supports_speed = False

    def _open_model(self, paths: list[Path]):
        return _MingModel.load(paths[0])

    def _voices_from(self, paths: list[Path]) -> list[str]:
        return list(MING_VOICES)


# Ming-3.0's built-in English voices (its other built-in voices are Chinese).
MING_VOICES = ("US_Emma", "US_James", "US_Stella", "UK_Charlotte", "UK_George")


def phonon_voices_in(voices_dir: Path) -> list[str]:
    """English voice names from a Phonon voice catalog folder, catalog order."""
    names: list[str] = []
    try:
        with open(Path(voices_dir) / "voices.jsonl", encoding="utf-8") as catalog:
            for line in catalog:
                line = line.strip()
                if not line:
                    continue
                entry = json.loads(line)
                if entry.get("language") == "en" and entry.get("name"):
                    names.append(str(entry["name"]))
    except (OSError, ValueError):
        return []
    return names
