# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""`lw models`: see where every model lives, download one, remove one."""

import sys
import threading
import time

from .constants import C_BOLD, C_CYAN, C_DIM, C_GREEN, C_RED, C_RESET, C_YELLOW


def _tilde(path) -> str:
    from pathlib import Path

    text = str(path)
    home = str(Path.home())
    return "~" + text[len(home):] if text.startswith(home) else text


def download_with_progress(spec, *, quiet: bool = False, repair: bool = False) -> tuple[bool, str]:
    """Download a model with a live progress line. Returns (ok, error).

    Ctrl+C cancels cleanly: what arrived stays on disk and the next run
    continues from there. ``repair`` fetches files again that are on disk
    with the wrong size.
    """
    from whisper_voice.engines.model_store import (
        DownloadCanceled,
        DownloadError,
        format_bytes,
    )
    from whisper_voice.engines.status import ensure_model_spec_cached

    if spec.load_path is not None and not repair:
        return True, ""

    cancel = threading.Event()
    interactive = sys.stdout.isatty() and not quiet
    state = {"last": 0.0, "shown": False}

    def on_progress(progress) -> None:
        now = time.monotonic()
        if now - state["last"] < (0.5 if interactive else 15.0):
            return
        state["last"] = now
        total = progress.total_bytes
        percent = int(100 * progress.done_bytes / total) if total else 0
        speed = f"{progress.speed_bps / 1024 / 1024:.1f} MB/s" if progress.speed_bps > 0 else ""
        eta = ""
        if progress.eta_seconds is not None and progress.eta_seconds > 0:
            minutes, seconds = divmod(progress.eta_seconds, 60)
            eta = f"{minutes}m {seconds:02d}s left" if minutes else f"{seconds}s left"
        line = (
            f"  {format_bytes(progress.done_bytes)} of {format_bytes(total)}"
            f"  {percent:3d}%  {speed}  {eta}"
        ).rstrip()
        if interactive:
            sys.stdout.write("\r\033[K" + line)
            sys.stdout.flush()
            state["shown"] = True
        elif not quiet:
            print(line, flush=True)

    result: dict = {}

    def run() -> None:
        try:
            extra = {"repair": True} if repair else {}
            ensure_model_spec_cached(spec, cancel_event=cancel, on_progress=on_progress, **extra)
            result["ok"] = True
        except DownloadCanceled:
            result["error"] = "Download canceled. Run it again to continue where it stopped."
        except DownloadError as exc:
            result["error"] = str(exc)
        except Exception as exc:  # noqa: BLE001 - report, never crash the CLI
            result["error"] = f"{spec.label} could not be downloaded: {exc}"

    # The transfer runs in a worker so Ctrl+C reaches this thread at once.
    worker = threading.Thread(target=run, daemon=True)
    worker.start()
    try:
        while worker.is_alive():
            worker.join(timeout=0.2)
    except KeyboardInterrupt:
        cancel.set()
        worker.join(timeout=10)
    if state["shown"]:
        sys.stdout.write("\r\033[K")
        sys.stdout.flush()
    if result.get("ok"):
        return True, ""
    return False, result.get("error", "Download canceled. Run it again to continue where it stopped.")


def _damaged_bytes(spec) -> int:
    """Bytes the Hub lists for a model that are missing or the wrong size here.

    A model can look present and still not load when a file was cut short.
    Returns 0 when everything matches, or when the Hub cannot be asked (the
    copy on disk is then taken as it is).
    """
    if spec.ref.is_folder or not spec.repo:
        return 0
    from whisper_voice.engines.model_store import DownloadError, plan_download, snapshot_commit

    # Compare with the commit this copy came from, not the repo's newest: a
    # newer upload on the Hub is not damage. A copy outside the managed cache
    # (an older version's folder) has no commit and is taken as it is.
    revision = snapshot_commit(spec.load_path)
    if revision is None:
        return 0
    try:
        plan = plan_download(
            spec.repo, spec.allow_patterns, label=spec.label, use_cache=False, revision=revision
        )
    except DownloadError:
        return 0
    return plan.missing_bytes if plan.missing_files else 0


def _targets() -> list[dict]:
    """Every model the app can keep on this Mac, with its current state."""
    from whisper_voice.config import get_config
    from whisper_voice.engines import ENGINE_REGISTRY
    from whisper_voice.engines.mlx_catalog import MLX_MODELS
    from whisper_voice.engines.status import (
        MANAGED_ENGINES,
        engine_model_spec,
        kokoro_model_spec,
        ming_model_spec,
        model_spec_status,
        phonon_model_spec,
        phonon_voices_spec,
    )

    cfg = get_config()
    active = cfg.transcription.engine
    rows: list[dict] = []

    def add(key: str, spec, *, in_use: bool, note: str = "", extra=()) -> None:
        status = model_spec_status(spec)
        rows.append({
            "key": key,
            "label": spec.label,
            "spec": spec,
            # Downloads that belong to this model (Phonon's voice files).
            "extra": tuple(extra),
            "status": status,
            "in_use": in_use,
            "note": note,
        })

    for engine_id in MANAGED_ENGINES:
        if engine_id == "mlx":
            continue
        try:
            spec = engine_model_spec(engine_id)
        except ValueError as exc:
            rows.append({"key": engine_id, "label": ENGINE_REGISTRY[engine_id].name, "error": str(exc)})
            continue
        if spec is not None:
            add(engine_id, spec, in_use=active == engine_id)

    selected = cfg.mlx.model
    seen_custom = False
    for model in MLX_MODELS:
        spec = engine_model_spec("mlx", model.id)
        is_selected = selected in (model.id, model.repo)
        seen_custom = seen_custom or is_selected
        add(model.id, spec, in_use=active == "mlx" and is_selected, note=model.languages)
    if not seen_custom:
        try:
            spec = engine_model_spec("mlx", selected)
            add("mlx", spec, in_use=active == "mlx", note="custom model")
        except ValueError as exc:
            rows.append({"key": "mlx", "label": "Model library", "error": str(exc)})

    voice_models = (
        ("kokoro", "Kokoro voice", lambda: kokoro_model_spec(cfg.kokoro_tts.model), (), "text-to-speech voice"),
        ("phonon", "Phonon voice", lambda: phonon_model_spec(cfg.phonon_tts.model),
         (phonon_voices_spec(),), "text-to-speech voice, English, with its voices"),
        ("ming", "Ming-3.0 voice", lambda: ming_model_spec(cfg.ming_tts.model), (),
         "text-to-speech voice, the most natural"),
    )
    for key, label, make_spec, extra, note in voice_models:
        try:
            add(key, make_spec(), in_use=cfg.tts.enabled and cfg.tts.provider == key, note=note, extra=extra)
        except ValueError as exc:
            rows.append({"key": key, "label": label, "error": str(exc)})
    return rows


def _show() -> None:
    from whisper_voice.config import get_config
    from whisper_voice.engines.model_store import MODEL_DIR, format_bytes, free_disk_bytes
    from whisper_voice.engines.remote_support import try_resolve_endpoint

    print()
    print(f"  {C_BOLD}Models on this Mac{C_RESET}  {C_DIM}{_tilde(MODEL_DIR)} · {format_bytes(free_disk_bytes())} free{C_RESET}")
    print()
    width = max(len(row["key"]) for row in _targets())
    for row in _targets():
        key = f"{C_CYAN}{row['key']:<{width}}{C_RESET}"
        if "error" in row:
            print(f"  {key}  {C_RED}{row['error']}{C_RESET}")
            continue
        status = row["status"]
        if status["downloaded"]:
            state = f"{C_GREEN}on disk{C_RESET}  {format_bytes(status['size_mb'] * 1024 * 1024)}"
        elif status["download_status"] == "partial":
            state = f"{C_YELLOW}partly downloaded{C_RESET}"
        elif status["download_status"] == "folder_missing":
            state = f"{C_RED}{status.get('message')}{C_RESET}"
        else:
            size = status.get("download_size_bytes")
            state = f"{C_DIM}not downloaded{C_RESET}" + (f"  {C_DIM}{format_bytes(size)}{C_RESET}" if size else "")
        mark = f"  {C_GREEN}in use{C_RESET}" if row["in_use"] else ""
        print(f"  {key}  {row['label']}{mark}")
        where = _tilde(status["cache_dir"]) if status["downloaded"] else (status.get("hf_repo") or "")
        detail = "  ".join(part for part in (state, row.get("note", "")) if part)
        print(f"  {'':<{width}}  {detail}")
        if where:
            print(f"  {'':<{width}}  {C_DIM}{where}{C_RESET}")

    cfg = get_config()
    if cfg.remote.base_url:
        endpoint, error = try_resolve_endpoint(cfg.remote.base_url)
        print()
        print(f"  {C_BOLD}Model on a server{C_RESET}")
        if endpoint is None:
            print(f"  {C_RED}{error}{C_RESET}")
        else:
            mark = f"  {C_GREEN}in use{C_RESET}" if cfg.transcription.engine == "remote" else ""
            print(f"  {C_CYAN}remote{C_RESET}  {cfg.remote.model or '(no model set)'}{mark}")
            print(f"          {endpoint.location_label}  {C_DIM}{endpoint.host}{C_RESET}")
    print()
    print(f"  {C_DIM}lw models download <name>   lw models remove <name>   lw remote{C_RESET}")
    print()


def _find(name: str) -> dict | None:
    for row in _targets():
        if row["key"] == name.lower():
            return row
    return None


def _download_extra(row: dict) -> None:
    """Fetch the downloads that belong to a model, such as Phonon's voices."""
    for extra in row.get("extra", ()):
        if extra.load_path is not None:
            continue
        print(f"{C_DIM}Downloading {extra.label}{C_RESET}")
        ok, error = download_with_progress(extra)
        if not ok:
            print(f"{C_RED}{error}{C_RESET}", file=sys.stderr)
            sys.exit(1)


def cmd_models(args: list) -> None:
    """Show, download or remove models."""
    if not args:
        _show()
        return
    sub, rest = args[0], args[1:]

    if sub in ("-h", "--help", "help"):
        print("Usage: lw models [download <name> | remove <name>]")
        return

    if sub in ("download", "remove") and len(rest) != 1:
        print(f"{C_RED}Usage: lw models {sub} <name>{C_RESET}", file=sys.stderr)
        sys.exit(1)

    if sub not in ("download", "remove"):
        print(f"{C_RED}Unknown: lw models {sub}{C_RESET}", file=sys.stderr)
        sys.exit(1)

    row = _find(rest[0])
    if row is None or "error" in row:
        names = ", ".join(r["key"] for r in _targets())
        reason = row["error"] if row else f"No model named '{rest[0]}'."
        print(f"{C_RED}{reason}{C_RESET}", file=sys.stderr)
        print(f"{C_DIM}Names: {names}{C_RESET}", file=sys.stderr)
        sys.exit(1)
    spec = row["spec"]

    if sub == "download":
        if spec.load_path is not None:
            damaged = _damaged_bytes(spec)
            if not damaged:
                _download_extra(row)
                print(f"{C_GREEN}{spec.label} is already on this Mac.{C_RESET}")
                return
            from whisper_voice.engines.model_store import format_bytes

            print(
                f"{C_YELLOW}{spec.label} is incomplete on this Mac "
                f"({format_bytes(damaged)} missing or damaged). Downloading that part again.{C_RESET}"
            )
            ok, error = download_with_progress(spec, repair=True)
            if not ok:
                print(f"{C_RED}{error}{C_RESET}", file=sys.stderr)
                sys.exit(1)
            _download_extra(row)
            print(f"{C_GREEN}{spec.label} is ready.{C_RESET}")
            return
        if spec.ref.is_folder:
            print(f"{C_RED}{row['status'].get('message')}{C_RESET}", file=sys.stderr)
            sys.exit(1)
        print(f"{C_DIM}Downloading {spec.label}{C_RESET}")
        ok, error = download_with_progress(spec)
        if not ok:
            print(f"{C_RED}{error}{C_RESET}", file=sys.stderr)
            sys.exit(1)
        _download_extra(row)
        print(f"{C_GREEN}{spec.label} is ready.{C_RESET}")
        return

    from whisper_voice.engines.status import remove_model_spec

    if row["in_use"]:
        print(f"{C_RED}{spec.label} is in use. Switch to another model first.{C_RESET}", file=sys.stderr)
        sys.exit(1)
    if spec.ref.is_folder:
        print(f"{C_RED}{spec.label} is in your own folder. Local Whisper does not delete it.{C_RESET}", file=sys.stderr)
        sys.exit(1)
    removed_extra = [remove_model_spec(extra) for extra in row.get("extra", ())]
    if remove_model_spec(spec) or any(removed_extra):
        print(f"{C_GREEN}Removed {spec.label}.{C_RESET}")
    else:
        print(f"{C_DIM}{spec.label} was not on this Mac.{C_RESET}")
