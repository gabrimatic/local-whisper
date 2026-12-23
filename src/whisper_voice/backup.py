# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Backup manager for Local Whisper.

Handles persistence of audio recordings and transcriptions.
"""

import glob
import os
import shutil
import threading
import time
import wave
from datetime import datetime
from pathlib import Path

import numpy as np

from .config import get_config
from .utils import log

_LOW_SPACE_LOCK = threading.Lock()

_MIN_FREE_BYTES = 200 * 1024 * 1024
_LOW_SPACE_WARNED: dict = {"last_ts": 0.0}


def _has_free_space(path: Path, required_bytes: int = _MIN_FREE_BYTES) -> bool:
    """True when path's filesystem has at least required_bytes free. Fails safe."""
    try:
        free = shutil.disk_usage(str(path)).free
    except OSError:
        return True
    if free >= required_bytes:
        return True
    now = time.time()
    with _LOW_SPACE_LOCK:
        if now - _LOW_SPACE_WARNED["last_ts"] > 60:
            log(
                f"Low disk space: {free / 1024 / 1024:.0f} MB free at {path} "
                f"(need {required_bytes / 1024 / 1024:.0f} MB)",
                "ERR",
            )
            _LOW_SPACE_WARNED["last_ts"] = now
    return False


class Backup:
    """Manages backup of audio files and transcription text."""

    def __init__(self):
        config = get_config()
        self._dir = config.backup.path
        self._dir.mkdir(parents=True, exist_ok=True)
        try:
            self._dir.chmod(0o700)
        except OSError:
            pass
        self._history_dir = self._dir / "history"
        self._history_dir.mkdir(parents=True, exist_ok=True)
        self._audio_history_dir = self._dir / "audio_history"
        self._audio_history_dir.mkdir(parents=True, exist_ok=True)
        self._lock = threading.Lock()
        # Stem minted by save_audio for the in-flight session; consumed by
        # save_history so both files share it (audio<->text association).
        self._session_stem: str | None = None

    @property
    def audio_path(self) -> Path:
        """Path to last recording audio file (raw, unprocessed - for backup/retry)."""
        return self._dir / "last_recording.wav"

    @property
    def processed_audio_path(self) -> Path:
        """Path to processed audio file (used only for transcription, not for retry)."""
        return self._dir / "last_recording_processed.wav"

    @property
    def raw_path(self) -> Path:
        """Path to raw transcription (before grammar fix)."""
        return self._dir / "last_raw.txt"

    @property
    def text_path(self) -> Path:
        """Path to final transcription text."""
        return self._dir / "last_transcription.txt"

    @property
    def history_dir(self) -> Path:
        """Directory for all history files."""
        return self._history_dir

    @property
    def audio_history_dir(self) -> Path:
        """Directory for all audio history files."""
        return self._audio_history_dir

    def _history_filename(self) -> Path:
        """Generate a unique history filename using timestamp + microseconds."""
        # Use full microsecond precision to avoid collisions
        ts = datetime.now().strftime("%Y%m%d_%H%M%S_%f")
        return self._history_dir / f"{ts}.txt"

    def _consume_session_stem(self) -> str | None:
        """Return and clear the stem save_audio minted for this session."""
        stem = self._session_stem
        self._session_stem = None
        return stem

    def save_audio(self, data: np.ndarray) -> Path | None:
        """Save audio data to WAV file.

        Writes to last_recording.wav (for retry) AND a timestamped copy in
        audio_history/ so previous recordings are never lost. Keeps the last
        history_limit recordings and prunes older ones.
        """
        config = get_config()
        # Invalidate any stem left over from a session that aborted before
        # save_history consumed it — otherwise THIS session's text entry
        # could be joined to the previous session's recording.
        self._session_stem = None
        if not _has_free_space(self._dir):
            self._drop_stale_last_recording()
            return None
        # Clean up stale segment files from previous long recordings
        for seg_file in glob.glob(os.path.join(self._dir, "last_recording_[0-9]*.wav")):
            try:
                os.remove(seg_file)
            except OSError:
                pass
        with self._lock:
            try:
                safe = np.nan_to_num(data, nan=0.0, posinf=0.0, neginf=0.0)
                safe = np.clip(safe, -1.0, 1.0)
                audio_int16 = (safe * 32767).astype(np.int16)
                audio_bytes = audio_int16.tobytes()

                # Write to the canonical last_recording.wav (for retry)
                with wave.open(str(self.audio_path), 'wb') as w:
                    w.setnchannels(1)
                    w.setsampwidth(2)
                    w.setframerate(config.audio.sample_rate)
                    w.writeframes(audio_bytes)

                # Also write a timestamped copy to audio_history/. The stem
                # is remembered so save_history() names this session's text
                # entry identically — that shared stem is what associates a
                # transcription with its recording in the UI.
                try:
                    ts = datetime.now().strftime("%Y%m%d_%H%M%S_%f")
                    history_path = self._audio_history_dir / f"{ts}.wav"
                    with wave.open(str(history_path), 'wb') as w:
                        w.setnchannels(1)
                        w.setsampwidth(2)
                        w.setframerate(config.audio.sample_rate)
                        w.writeframes(audio_bytes)
                    self._session_stem = ts
                    self._prune_audio_history()
                except Exception as e:
                    log(f"Audio history save warning: {e}", "WARN")

                return self.audio_path
            except Exception as e:
                log(f"Save failed: {e}", "ERR")
                self._drop_stale_last_recording()
                return None

    def _drop_stale_last_recording(self):
        """Remove last_recording.wav after a failed save.

        Left in place it holds the PREVIOUS recording (or a half-written
        file), and Retry would deliver that as this session's text. The
        previous recording keeps its timestamped copy in audio_history/.
        """
        try:
            self.audio_path.unlink(missing_ok=True)
        except OSError:
            pass

    def _prune_audio_history(self):
        """Remove oldest audio history files, keeping history_limit most recent."""
        try:
            limit = get_config().backup.history_limit
            wav_files = sorted(
                self._audio_history_dir.glob("*.wav"),
                key=lambda p: p.name,
                reverse=True,
            )
            for old_file in wav_files[limit:]:
                try:
                    old_file.unlink()
                except OSError:
                    pass
        except Exception:
            pass  # Non-critical; don't let pruning failures break anything

    def save_raw(self, text: str):
        """Save raw transcription (before grammar fix)."""
        with self._lock:
            try:
                self.raw_path.write_text(text, encoding='utf-8')
            except Exception as e:
                log(f"Save raw failed: {e}", "ERR")

    def save_text(self, text: str):
        """Save final corrected text."""
        with self._lock:
            try:
                self.text_path.write_text(text, encoding='utf-8')
            except Exception as e:
                log(f"Save text failed: {e}", "ERR")

    def save_history(self, raw_text: str, final_text: str):
        """Save raw + final transcript for this session."""
        if not raw_text and not final_text:
            return
        raw_text = raw_text or ""
        final_text = final_text or raw_text
        payload = f"RAW:\n{raw_text}\n\nFIXED:\n{final_text}"
        with self._lock:
            try:
                # Reuse the stem save_audio minted for this session so the
                # text entry and its recording share a filename stem — the
                # join key for "play this transcription's audio" in the UI.
                stem = self._consume_session_stem()
                path = (
                    self._history_dir / f"{stem}.txt"
                    if stem
                    else self._history_filename()
                )
                # Use exclusive creation mode to handle the unlikely case of collision
                try:
                    with open(path, 'x', encoding='utf-8') as f:
                        f.write(payload)
                except FileExistsError:
                    # Extremely rare: add process ID if collision occurs
                    ts = datetime.now().strftime("%Y%m%d_%H%M%S_%f")
                    path = self._history_dir / f"{ts}_{os.getpid()}.txt"
                    path.write_text(payload, encoding='utf-8')
                self._prune_text_history()
            except Exception as e:
                log(f"Save history failed: {e}", "ERR")

    def save_processed_audio(self, data: np.ndarray) -> Path | None:
        """Save processed audio for transcription (separate from raw backup)."""
        config = get_config()
        with self._lock:
            try:
                safe = np.nan_to_num(data, nan=0.0, posinf=0.0, neginf=0.0)
                safe = np.clip(safe, -1.0, 1.0)
                audio = (safe * 32767).astype(np.int16)
                with wave.open(str(self.processed_audio_path), 'wb') as w:
                    w.setnchannels(1)
                    w.setsampwidth(2)
                    w.setframerate(config.audio.sample_rate)
                    w.writeframes(audio.tobytes())
                return self.processed_audio_path
            except Exception as e:
                log(f"Save processed audio failed: {e}", "ERR")
                return None

    def save_audio_segment(self, data: np.ndarray, index: int) -> Path | None:
        """Save a segment of a long recording. Returns path or None on failure."""
        config = get_config()
        if not _has_free_space(self._dir):
            return None
        path = self._dir / f"last_recording_{index}.wav"
        with self._lock:
            try:
                safe = np.nan_to_num(data, nan=0.0, posinf=0.0, neginf=0.0)
                safe = np.clip(safe, -1.0, 1.0)
                audio = (safe * 32767).astype(np.int16)
                with wave.open(str(path), 'wb') as w:
                    w.setnchannels(1)
                    w.setsampwidth(2)
                    w.setframerate(config.audio.sample_rate)
                    w.writeframes(audio.tobytes())
                return path
            except Exception as e:
                log(f"Save segment failed: {e}", "ERR")
                return None

    def get_audio(self) -> Path:
        """Get path to last audio file, or None if missing."""
        return self.audio_path if self.audio_path.exists() else None

    def get_text(self) -> str:
        """Get last transcription text, or None if missing."""
        if self.text_path.exists():
            try:
                return self.text_path.read_text('utf-8')
            except Exception as e:
                log(f"Read text failed: {e}", "ERR")
        return None

    def get_history(self, limit: int = 100) -> list:
        """Read text history files, newest first.

        Returns a list of dicts with keys: path, timestamp, raw, fixed.
        """
        results = []
        try:
            txt_files = sorted(
                self._history_dir.glob("*.txt"),
                key=lambda p: p.name,
                reverse=True,
            )
            for path in txt_files[:limit]:
                try:
                    # Parse timestamp from filename (YYYYMMDD_HHMMSS_ffffff[_pid].txt)
                    stem = path.stem.split("_")
                    # stem[0]=date, stem[1]=time, stem[2]=microseconds
                    ts_str = f"{stem[0]}_{stem[1]}_{stem[2]}"
                    ts = datetime.strptime(ts_str, "%Y%m%d_%H%M%S_%f")
                except (ValueError, IndexError):
                    ts = datetime.fromtimestamp(path.stat().st_mtime)

                try:
                    content = path.read_text(encoding='utf-8')
                    raw = ""
                    fixed = ""
                    if "RAW:\n" in content and "\n\nFIXED:\n" in content:
                        parts = content.split("\n\nFIXED:\n", 1)
                        raw = parts[0].removeprefix("RAW:\n")
                        fixed = parts[1] if len(parts) > 1 else raw
                    else:
                        raw = content
                        fixed = content
                    results.append({"path": path, "timestamp": ts, "raw": raw, "fixed": fixed})
                except Exception as e:
                    log(f"History read error ({path.name}): {e}", "WARN")
        except Exception as e:
            log(f"History listing error: {e}", "WARN")
        return results

    def get_audio_history(self) -> list:
        """Return audio history files, newest first.

        Returns a list of dicts with keys: path, timestamp.
        """
        results = []
        try:
            wav_files = sorted(
                self._audio_history_dir.glob("*.wav"),
                key=lambda p: p.name,
                reverse=True,
            )
            for path in wav_files:
                try:
                    stem = path.stem.split("_")
                    ts_str = f"{stem[0]}_{stem[1]}_{stem[2]}"
                    ts = datetime.strptime(ts_str, "%Y%m%d_%H%M%S_%f")
                except (ValueError, IndexError):
                    ts = datetime.fromtimestamp(path.stat().st_mtime)
                results.append({"path": path, "timestamp": ts})
        except Exception as e:
            log(f"Audio history listing error: {e}", "WARN")
        return results

    def _prune_text_history(self):
        """Remove oldest text history files, keeping history_limit most recent."""
        try:
            limit = get_config().backup.history_limit
            txt_files = sorted(
                self._history_dir.glob("*.txt"),
                key=lambda p: p.name,
                reverse=True,
            )
            for old_file in txt_files[limit:]:
                try:
                    old_file.unlink()
                except OSError:
                    pass
        except Exception:
            pass  # Non-critical; don't let pruning failures break anything
