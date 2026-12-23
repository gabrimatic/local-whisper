# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Pipeline mixin: audio processing, transcription, grammar, output, retry/copy."""

import subprocess
import threading
import time

import numpy as np

from . import recovery
from .dictation_commands import apply_dictation_commands
from .long_session import LONG_SESSION_THRESHOLD_SECONDS, SessionChunk, SessionLog, gap_marker
from .replacements import apply_replacements
from .utils import (
    CLIPBOARD_TIMEOUT,
    LOG_TRUNCATE,
    PREVIEW_TRUNCATE,
    is_hallucination,
    log,
    play_sound,
    send_notification,
    strip_hallucination_lines,
    truncate,
)
from .watchdog import TimedOut, run_with_timeout

_TRANSCRIBE_WATCHDOG_SECONDS = 20 * 60
_GRAMMAR_WATCHDOG_SECONDS = 90
_PASTE_WATCHDOG_SECONDS = 8
_MIN_CLIP_SECONDS = 0.5
_TRANSCRIBE_HEARTBEAT_SECONDS = 2.0
_GRAMMAR_NOTICE_INTERVAL_SECONDS = 60.0

# Error returned when the engine heard nothing. Not a failure: a silent chunk
# of a long session simply has no text.
NO_SPEECH = "No speech"


class PipelineMixin:
    """Handles the full transcription pipeline and text output."""

    # ------------------------------------------------------------------
    # Processing pipeline
    # ------------------------------------------------------------------

    def _process(self, audio, *, paste_at_cursor: bool = False):
        """Process recorded audio: transcribe, fix grammar, deliver text."""
        marker_written = False
        try:
            config = self.config

            # 0a. Reject accidental short taps before running VAD/STFT/engine.
            clip_seconds = len(audio) / config.audio.sample_rate if len(audio) else 0.0
            if clip_seconds < _MIN_CLIP_SECONDS:
                log(f"Clip too short ({clip_seconds:.2f}s) — ignoring", "WARN")
                self._show_error("Too short", f"Clip too short ({clip_seconds:.2f}s)")
                return

            # 0. Save raw audio in background (independent of processing)
            _raw_save_result: list = [None]

            def _save_raw():
                _raw_save_result[0] = self.backup.save_audio(audio)

            _raw_save_thread = threading.Thread(target=_save_raw, daemon=True)
            _raw_save_thread.start()

            # Reload inside the try: a failed reload must still release _busy
            # and the monitor in finally, and the raw audio above stays saved
            # for Retry.
            if self._touch_model_activity() is False:
                self._show_error("Model reload failed", "Failed to reload transcription engine")
                return

            # 1. Audio pre-processing (VAD, noise reduction, normalization)
            self._current_status = "Processing..."
            self._send_state_update()
            try:
                processed = self.audio_processor.process(
                    audio, config.audio.sample_rate, config=config
                )
            except Exception as e:
                log(f"Audio processing failed: {e}", "ERR")
                log("Falling back to raw audio for transcription", "WARN")
                from .audio_processor import ProcessedAudio
                processed = ProcessedAudio(
                    audio=audio,
                    raw_audio=audio,
                    has_speech=True,
                    speech_ratio=1.0,
                    peak_level=float(np.max(np.abs(audio))) if len(audio) > 0 else 0.0,
                    duration=len(audio) / config.audio.sample_rate,
                    segments=[(0, len(audio))],
                )

            _raw_save_thread.join(timeout=5.0)
            if _raw_save_thread.is_alive():
                log("Raw audio save is taking unusually long (I/O slow?)", "WARN")
            elif _raw_save_result[0]:
                log(f"Raw audio saved ({len(audio) / config.audio.sample_rate:.1f}s)", "OK")
            else:
                log("CRITICAL: Raw audio save failed! Recording exists only in memory.", "ERR")

            # Mark only once THIS recording is on disk, so a crash can never
            # replay an older last_recording.wav in its place.
            if not _raw_save_thread.is_alive() and _raw_save_result[0]:
                recovery.mark_processing(_raw_save_result[0])
                marker_written = True

            if not processed.has_speech:
                log("No speech detected (VAD)", "WARN")
                self._show_error("No speech", "No speech detected in recording")
                return

            audio = processed.audio
            duration_seconds = len(audio) / config.audio.sample_rate

            # 2. Route short vs long sessions differently. Long sessions
            # persist each chunk's transcription before moving on to the
            # next so a mid-session crash loses at most one chunk of work.
            is_long = duration_seconds >= LONG_SESSION_THRESHOLD_SECONDS
            missing_parts = 0
            if is_long:
                original_raw, final_text, err, missing_parts = self._process_long_session(
                    audio, processed, config,
                )
                if err:
                    self._show_error(err, f"Long session failed: {err}")
                    self._notify("Transcription Failed", err)
                    return
                self.backup.save_raw(original_raw)
                log(f"Raw: {truncate(original_raw, LOG_TRUNCATE)}", "OK")
            else:
                if self.transcriber.supports_long_audio:
                    segments = [audio]
                else:
                    segments = self.audio_processor.segment_long_audio(
                        audio, config.audio.sample_rate, segments=processed.segments
                    )

                if len(segments) == 1:
                    path = self.backup.save_processed_audio(segments[0])
                    if not path:
                        self._show_error("Save failed", "Processed audio save failed")
                        return

                    raw_text, err = self._transcribe_and_validate(path)
                    if err:
                        self._show_error(err, f"Transcription failed: {err}")
                        self._notify("Transcription Failed", err)
                        return
                else:
                    raw_text, err = self._transcribe_segments(segments)
                    if err:
                        self._show_error(err, f"Transcription failed: {err} (raw audio saved for retry)")
                        self._notify("Transcription Failed", f"{err} (raw audio saved)")
                        return

                self.backup.save_raw(raw_text)
                log(f"Raw: {truncate(raw_text, LOG_TRUNCATE)}", "OK")

                # Snapshot before dictation mutates raw_text.
                original_raw = raw_text

                # 3. Dictation commands (before grammar so grammar sees punctuation we inserted)
                raw_text = self._apply_dictation_commands(raw_text)

                # 4. Grammar correction
                self._check_grammar_connection()
                final_text = self._apply_grammar(raw_text)

                # 5. Vocabulary replacements (last text transformation)
                final_text = self._apply_replacements(final_text)

            # 6. Copy to clipboard / paste at cursor
            should_paste = self._should_paste_transcription(paste_at_cursor)
            clipboard_ok = self._deliver_transcription_text(
                final_text,
                paste_at_cursor=paste_at_cursor,
            )

            # 7. Save backup
            self.backup.save_text(final_text)
            self.backup.save_history(original_raw, final_text)

            # 7. Send result
            if clipboard_ok:
                self._show_success(final_text, pasted=should_paste, incomplete=missing_parts > 0)
                self._notify("Transcription Complete", truncate(final_text, PREVIEW_TRUNCATE))
            else:
                self._report_delivery_failure(final_text, pasted=should_paste)

        except Exception as e:
            log(f"Processing error: {e}", "ERR")
            try:
                self._show_error("Error", f"Error: {e}")
                self._notify("Transcription Error", str(e))
            except Exception:
                pass
        finally:
            # Restart the pre-buffer monitor BEFORE releasing _busy so a
            # hotkey press between release and monitor-restart can't race
            # the rebuild against Recorder.start()'s own stop_monitoring.
            with self._state_lock:
                try:
                    self.recorder.start_monitoring()
                except Exception:
                    pass
                self._busy = False
            if marker_written:
                recovery.clear_marker()

    # ------------------------------------------------------------------
    # Result display helpers
    # ------------------------------------------------------------------

    def _notify(self, title: str, body: str):
        if self.config.ui.notifications_enabled:
            send_notification(title, body)

    def _show_error(self, status: str, log_msg: str = None):
        if log_msg:
            log(log_msg, "ERR")
        if self.config.ui.sounds_enabled:
            play_sound("Basso")
        self._notify("Error", status)
        self._send_state_error(status)
        threading.Timer(2.0, self._reset_to_idle).start()

    def _show_success(self, text: str, *, pasted: bool | None = None, incomplete: bool = False):
        """Display success state. ``incomplete`` flags text with gap markers."""
        if self.config.ui.sounds_enabled:
            play_sound("Glass")
        if pasted is None:
            pasted = self.config.ui.auto_paste
        if pasted:
            log(f"Pasted: {truncate(text, PREVIEW_TRUNCATE)}", "OK")
            self._send_state_done(text, status="Pasted with gaps" if incomplete else "Pasted!")
        else:
            log(f"Copied: {truncate(text, PREVIEW_TRUNCATE)}", "OK")
            self._send_state_done(text, status="Copied with gaps" if incomplete else "Copied!")
        self._send_history_update()
        threading.Timer(1.5, self._reset_to_idle).start()

    def _report_delivery_failure(self, text: str, *, pasted: bool):
        """Show a failed paste/copy while keeping the text reachable.

        The text is already in history; a failed paste still leaves it on
        the clipboard so the user can paste it by hand.
        """
        copied = bool(pasted) and self._copy_to_clipboard(text, show_error=False)
        self._send_history_update()
        if copied:
            self._show_error("Paste failed. Text copied.", "Auto-paste failed. The text is on the clipboard.")
        else:
            self._show_error("Copy failed. Use Copy Last.", "Clipboard write failed. The text is saved in history.")

    def _notify_grammar_skipped(self, reason: str):
        """Tell the user grammar was skipped, at most once a minute.

        A long session polishes chunk by chunk; one dead backend must not
        raise a notification per chunk.
        """
        now = time.monotonic()
        last = getattr(self, "_last_grammar_notice", 0.0)
        if last and now - last < _GRAMMAR_NOTICE_INTERVAL_SECONDS:
            return
        self._last_grammar_notice = now
        self._notify("Grammar skipped", f"{reason}. Delivered the raw transcription.")

    # ------------------------------------------------------------------
    # Grammar helpers
    # ------------------------------------------------------------------

    def _check_grammar_connection(self):
        """Check and update grammar backend availability (lazy reconnect)."""
        with self._grammar_lock:
            grammar = self.grammar
            if not self.config.grammar.enabled or grammar is None:
                return
            elapsed = time.monotonic() - self._grammar_last_check
            # TTL cache both ways: a healthy backend isn't re-probed for 30s,
            # and an offline one isn't re-probed for 5s — otherwise every
            # dictation pays a blocking connection attempt while it's down.
            if self._grammar_ready and elapsed < 30.0:
                return
            if not self._grammar_ready and self._grammar_last_check > 0 and elapsed < 5.0:
                return

        backend_now = grammar.running()  # network probe outside the lock

        with self._grammar_lock:
            self._grammar_last_check = time.monotonic()
            if backend_now and not self._grammar_ready:
                log(f"{grammar.name} connected! Grammar correction enabled", "OK")
                self._grammar_ready = True
            elif not backend_now and self._grammar_ready:
                log(f"{grammar.name} disconnected", "WARN")
                self._grammar_ready = False

    def _apply_grammar(self, raw_text: str) -> str:
        """Apply grammar under the watchdog. On any failure deliver raw_text."""
        with self._grammar_lock:
            grammar = self.grammar
            grammar_ready = self._grammar_ready
        if not self.config.grammar.enabled or not grammar_ready or grammar is None:
            return raw_text
        self._current_status = "Polishing..."
        self._send_state_update()
        log("Polishing text...", "AI")
        # Scale the budget with input size: a long dictation chunked by
        # max_chars legitimately needs more than the base window, and a
        # premature TimedOut both discards the polish AND leaves the
        # abandoned worker stacking requests on the local backend.
        watchdog_seconds = _GRAMMAR_WATCHDOG_SECONDS + len(raw_text) / 50.0
        try:
            result = run_with_timeout(
                grammar.fix,
                raw_text,
                timeout_seconds=watchdog_seconds,
                stage="grammar",
            )
        except Exception as e:
            log(f"Grammar fix crashed: {e}", "WARN")
            self._notify_grammar_skipped("Grammar backend error")
            return raw_text
        if isinstance(result, TimedOut):
            with self._grammar_lock:
                self._grammar_ready = False
            self._notify_grammar_skipped("Grammar timed out")
            return raw_text
        final_text, g_err = result
        if g_err:
            log(f"Grammar fix skipped: {g_err}", "WARN")
            self._notify_grammar_skipped(f"Grammar failed: {g_err}")
            return raw_text
        return final_text

    def _apply_replacements(self, text: str) -> str:
        """Apply vocabulary replacement rules. Case-insensitive, boundary-aware."""
        rules = self.config.replacements.rules
        if not self.config.replacements.enabled or not rules:
            return text
        try:
            return apply_replacements(text, rules)
        except Exception as e:
            log(f"Replacement pass failed: {e}", "WARN")
            return text

    def _apply_dictation_commands(self, text: str) -> str:
        """Apply voice dictation commands (new line, period, scratch that, etc.)."""
        try:
            return apply_dictation_commands(text)
        except Exception as e:
            log(f"Dictation command pass failed: {e}", "WARN")
            return text

    def _transcribe_and_validate(self, path, *, show_status: bool = True) -> tuple:
        """Transcribe under the watchdog. Returns (raw_text, error).

        CLI jobs pass show_status=False so they never drive the dictation
        overlay.
        """
        log("Transcribing (this may take a moment)...")
        stop_heartbeat = threading.Event()
        if show_status:
            self._current_status = "Transcribing..."
            self._send_state_update()

            def _heartbeat():
                while not stop_heartbeat.wait(_TRANSCRIBE_HEARTBEAT_SECONDS):
                    try:
                        self._send_state_update()
                    except Exception:
                        pass

            threading.Thread(target=_heartbeat, daemon=True, name="transcribe-heartbeat").start()
        try:
            result = run_with_timeout(
                self.transcriber.transcribe,
                path,
                timeout_seconds=_TRANSCRIBE_WATCHDOG_SECONDS,
                stage="transcribe",
            )
        except Exception as e:
            return None, f"Transcription crashed: {e}"
        finally:
            stop_heartbeat.set()
        if isinstance(result, TimedOut):
            # Force reload: abandoned worker left MLX state mid-mutation.
            try:
                self.transcriber.reload()
            except Exception as e:
                log(f"Transcriber reload after timeout failed: {e}", "ERR")
            return None, f"Transcription timed out after {result.seconds:.0f}s"
        raw_text, err = result

        if err:
            log(f"Transcription failed: {err}", "ERR")
            return None, err

        if not raw_text or not raw_text.strip():
            return None, NO_SPEECH
        if not getattr(self.transcriber, "hallucination_prone", False):
            return raw_text, None

        original_text = raw_text
        cleaned_text, stripped = strip_hallucination_lines(raw_text)
        if stripped:
            log(
                f"Stripped hallucination (raw: {truncate(original_text, LOG_TRUNCATE)!r} "
                f"-> {truncate(cleaned_text, LOG_TRUNCATE)!r})",
                "WARN",
            )
            raw_text = cleaned_text

        if not raw_text or is_hallucination(raw_text):
            log(f"Rejected as hallucination: {truncate(original_text, LOG_TRUNCATE)!r}", "WARN")
            return None, NO_SPEECH

        return raw_text, None

    # ------------------------------------------------------------------
    # Clipboard
    # ------------------------------------------------------------------

    def _copy_to_clipboard(self, text: str, show_error: bool = True) -> bool:
        """Copy text to clipboard. Returns True on success."""
        try:
            subprocess.run(['pbcopy'], input=text.encode(), check=True, timeout=CLIPBOARD_TIMEOUT)
            return True
        except Exception as e:
            log(f"Copy failed: {e}", "ERR")
            if show_error:
                self._show_error("Copy failed", f"Copy failed: {e}")
            return False

    def _should_paste_transcription(self, paste_at_cursor: bool = False) -> bool:
        """Return whether this recording should paste at the active cursor."""
        return bool(paste_at_cursor or self.config.ui.auto_paste)

    def _deliver_transcription_text(
        self,
        text: str,
        *,
        paste_at_cursor: bool = False,
        show_copy_error: bool = False,
    ) -> bool:
        """Deliver transcribed text to the configured output surface."""
        if self._should_paste_transcription(paste_at_cursor):
            return self._paste_text_at_cursor(text)
        return self._copy_to_clipboard(text, show_error=show_copy_error)

    def _paste_text_at_cursor(self, text: str) -> bool:
        """Paste via save/Cmd+V/restore, under the watchdog."""
        try:
            ok = run_with_timeout(
                self._paste_text_at_cursor_inner,
                text,
                timeout_seconds=_PASTE_WATCHDOG_SECONDS,
                stage="paste",
            )
        except Exception as e:
            log(f"Auto-paste failed: {e}", "ERR")
            return False
        if isinstance(ok, TimedOut):
            log("Auto-paste timed out", "WARN")
            return False
        return bool(ok)

    def _paste_text_at_cursor_inner(self, text: str) -> bool:
        from .selection import ClipboardSnapshot

        try:
            # Full pasteboard snapshot (all types): a copied image, file or
            # rich text must survive the paste round trip, not become "".
            snapshot = ClipboardSnapshot.capture()

            subprocess.run(['pbcopy'], input=text.encode(), check=True, timeout=CLIPBOARD_TIMEOUT)
            time.sleep(0.05)

            result = subprocess.run(
                ['osascript', '-e', 'tell application "System Events" to keystroke "v" using command down'],
                capture_output=True, timeout=CLIPBOARD_TIMEOUT
            )
            if result.returncode != 0:
                # Leave the transcription on the clipboard so the user can
                # still paste it by hand.
                log(f"Auto-paste keystroke failed (code={result.returncode})", "ERR")
                return False

            time.sleep(0.4)

            if not snapshot.restore():
                log("Auto-paste: clipboard restore failed", "WARN")

            log("Auto-pasted at cursor", "OK")
            return True
        except Exception as e:
            log(f"Auto-paste failed: {e}", "ERR")
            return False

    # ------------------------------------------------------------------
    # Retry / copy last
    # ------------------------------------------------------------------

    def _retry(self, _):
        """Re-transcribe the last recording."""
        path = self.backup.get_audio()
        if not path:
            self._show_error("Nothing to retry", "Retry: no saved recording")
            return

        with self._state_lock:
            if self._busy:
                return
            self._busy = True

        def go():
            try:
                self._current_status = "Retrying..."
                self._send_state_update()
                log("Retrying...")
                if self._touch_model_activity() is False:
                    self._show_error("Model reload failed", "Failed to reload transcription engine")
                    return

                raw_text, err = self._transcribe_and_validate(path)
                if err:
                    self._show_error(err, f"Failed: {err}")
                    return

                original_raw = raw_text
                raw_text = self._apply_dictation_commands(raw_text)
                self._check_grammar_connection()
                final_text = self._apply_grammar(raw_text)

                final_text = self._apply_replacements(final_text)

                # Persist BEFORE delivering: a failed paste/copy must not lose
                # the text, and the history_update pushed next must already
                # include this retried entry.
                self.backup.save_text(final_text)
                self.backup.save_history(original_raw, final_text)

                should_paste = self._should_paste_transcription(False)
                ok = self._deliver_transcription_text(final_text, paste_at_cursor=False)
                if not ok:
                    self._report_delivery_failure(final_text, pasted=should_paste)
                    return
                self._show_success(final_text, pasted=should_paste)
            finally:
                with self._state_lock:
                    self._busy = False

        threading.Thread(target=go, daemon=True).start()

    def _copy(self, _):
        """Copy last transcription to clipboard."""
        text = self.backup.get_text()
        if not text:
            return
        if not self._copy_to_clipboard(text):
            return
        if self.config.ui.sounds_enabled:
            play_sound("Glass")
        log(f"Copied: {truncate(text, LOG_TRUNCATE)}", "OK")
        self._send_state_done(text)
        threading.Timer(1.5, self._reset_to_idle).start()

    # ------------------------------------------------------------------
    # Long session (chunked transcription + partial persistence)
    # ------------------------------------------------------------------

    def _process_long_session(self, audio, processed, config):
        """Chunked pipeline. Returns (original_raw, final_text, err, missing_parts).

        A chunk that fails leaves a visible gap marker in the text, so a
        partial transcript can never pass for a complete one.
        """
        segments = self.audio_processor.segment_long_audio(
            audio, config.audio.sample_rate, segments=processed.segments
        )
        total = len(segments)
        log(f"Long session: {total} chunks, {len(audio) / config.audio.sample_rate:.1f}s total", "INFO")
        self._check_grammar_connection()

        session = SessionLog(total_chunks=total)
        partial_final_parts: list[str] = []
        partial_raw_parts: list[str] = []
        failed: list[int] = []
        transcribed = 0

        def _mark_gap(index: int):
            # Final text only: raw stays what the engine actually heard.
            failed.append(index)
            partial_final_parts.append(gap_marker(index, total))

        for i, seg in enumerate(segments):
            status = f"Long session: chunk {i + 1}/{total}..."
            self._current_status = status
            self._send_state_update("processing", status_text=status)

            path = self.backup.save_audio_segment(seg, i)
            if not path:
                log(f"Chunk {i} save failed, marking a gap", "WARN")
                _mark_gap(i)
                continue

            raw_text, err = self._transcribe_and_validate(path)
            if err == NO_SPEECH:
                log(f"Chunk {i} has no speech", "INFO")
                # Logged as an empty chunk so crash recovery does not mark it
                # as a failed gap.
                session.append(SessionChunk(index=i, text="", raw="", ts=time.time()))
                continue
            if err or not raw_text:
                log(f"Chunk {i} transcription failed: {err or 'empty'}", "WARN")
                _mark_gap(i)
                continue

            raw_for_history = raw_text
            dictated = self._apply_dictation_commands(raw_text)
            fixed = self._apply_grammar(dictated)
            fixed = self._apply_replacements(fixed)

            chunk = SessionChunk(index=i, text=fixed, raw=raw_for_history, ts=time.time())
            session.append(chunk)
            partial_raw_parts.append(raw_for_history)
            partial_final_parts.append(fixed)
            transcribed += 1
            log(f"Long session chunk {i + 1}/{total}: {truncate(fixed, LOG_TRUNCATE)}", "OK")

        if not transcribed:
            session.close()
            return "", "", ("All chunks failed" if failed else NO_SPEECH), len(failed)

        if failed:
            log(f"Long session: {len(failed)}/{total} chunks failed: {failed}", "WARN")
            self._notify(
                "Transcription incomplete",
                f"{len(failed)} of {total} parts failed. The gaps are marked in the text.",
            )

        original_raw = " ".join(partial_raw_parts).strip()
        final_text = " ".join(partial_final_parts).strip()
        session.close()
        return original_raw, final_text, None, len(failed)

    def _transcribe_segments(self, segments):
        """Multi-segment transcription for WhisperKit under the long-session threshold."""
        log(f"Multi-segment transcription: {len(segments)} segments", "INFO")
        all_text: list[str] = []
        failed: list[int] = []
        for i, seg in enumerate(segments):
            self._current_status = f"Transcribing {i + 1}/{len(segments)}..."
            self._send_state_update()
            path = self.backup.save_audio_segment(seg, i)
            if not path:
                log(f"Segment {i} save failed, skipping", "WARN")
                failed.append(i)
                continue
            try:
                result = run_with_timeout(
                    self.transcriber.transcribe,
                    path,
                    timeout_seconds=_TRANSCRIBE_WATCHDOG_SECONDS,
                    stage="transcribe",
                )
            except Exception as e:
                log(f"Segment {i} transcription error: {e}", "ERR")
                failed.append(i)
                continue
            if isinstance(result, TimedOut):
                log(
                    f"Segment {i} transcription timed out after {result.seconds:.0f}s",
                    "ERR",
                )
                try:
                    self.transcriber.reload()
                except Exception as e:
                    log(f"Transcriber reload after segment timeout failed: {e}", "ERR")
                failed.append(i)
                continue
            text, seg_err = result
            if seg_err:
                log(f"Segment {i} transcription failed: {seg_err}", "WARN")
                failed.append(i)
                continue
            if text and not getattr(self.transcriber, "hallucination_prone", False):
                if text.strip():
                    all_text.append(text)
            elif text:
                cleaned, stripped = strip_hallucination_lines(text)
                if stripped:
                    log(f"Segment {i}: stripped hallucination", "WARN")
                if cleaned and not is_hallucination(cleaned):
                    all_text.append(cleaned)
        if failed:
            log(f"Warning: {len(failed)}/{len(segments)} segments failed: {failed}", "WARN")
        raw_text = " ".join(all_text).strip() if all_text else ""
        return (raw_text or None), (None if raw_text else "No speech")

# Crash-recovery entry points live in :mod:`whisper_voice.app_recovery`.
