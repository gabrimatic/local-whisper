# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Engine model management helpers.

Reports per-engine model status (on disk or not, size, where it lives, where
it runs) so every client can say what is installed and what a switch would
download, and offers removal so users can reclaim gigabytes without leaving
the app.
"""

import math
import shutil
import threading
from dataclasses import dataclass
from pathlib import Path

from .mlx_catalog import DEFAULT_MLX_MODEL, MLX_MODELS, find_mlx_model
from .model_store import (
    MODEL_DIR,
    DownloadError,
    ModelRef,
    ProgressCallback,
    cached_plan,
    dir_size_bytes,
    download_model,
    forget_plan,
    free_disk_bytes,
    hub_cache_dir,
    local_model_path,
    parse_model_ref,
    remove_cached_repo,
    remove_snapshot_subfolder,
    snapshot_commit,
)
from .qwen3_models import DEFAULT_QWEN3_ASR_MODEL, QWEN3_ASR_MODELS, qwen3_warm_sentinel_name

DEFAULT_PARAKEET_MODEL = "mlx-community/parakeet-tdt-0.6b-v3"
DEFAULT_KOKORO_MODEL = "mlx-community/Kokoro-82M-bf16"
GB = 1024 ** 3

# WhisperKit runs Core ML model packages from one shared Hugging Face repo
# that holds every variant side by side, one folder each.
WHISPERKIT_REPO = "argmaxinc/whisperkit-coreml"
WHISPERKIT_MODEL_PREFIX = "openai_whisper-"
WHISPERKIT_REQUIRED = (
    "config.json",
    "AudioEncoder.mlmodelc/coremldata.bin",
    "AudioEncoder.mlmodelc/weights/weight.bin",
    "TextDecoder.mlmodelc/coremldata.bin",
    "TextDecoder.mlmodelc/weights/weight.bin",
    "MelSpectrogram.mlmodelc/coremldata.bin",
)
# Where whisperkit-cli used to download models itself. A complete model found
# here is used as it is, so nobody downloads the same files twice.
WHISPERKIT_LEGACY_DIR = (
    Path.home() / "Documents" / "huggingface" / "models" / "argmaxinc" / "whisperkit-coreml"
)

# Engines whose weights this app downloads from Hugging Face itself.
MANAGED_ENGINES = ("parakeet_v3", "qwen3_asr", "mlx", "whisperkit")


@dataclass(frozen=True)
class ModelSpec:
    """Everything needed to find, download and load one engine's model."""

    engine_id: str
    label: str
    ref: ModelRef
    allow_patterns: tuple[str, ...] | None
    required_files: tuple[str, ...]
    warm_sentinel: str
    legacy_warm_sentinels: tuple[str, ...] = ()
    approx_bytes: int | None = None
    subfolder: str = ""
    # A complete copy kept somewhere else by an older version of the app.
    legacy_path: Path | None = None
    managed_by: str = "local"

    @property
    def repo(self) -> str | None:
        return self.ref.repo

    @property
    def load_path(self) -> Path | None:
        """The folder a runtime should load from, or None if not on disk."""
        if self.legacy_path is not None and _folder_complete(self.legacy_path, self.required_files):
            return self.legacy_path
        base = local_model_path(self.ref, self._base_required())
        if base is None:
            return None
        path = base / self.subfolder if self.subfolder else base
        return path if path.is_dir() else None

    def _base_required(self) -> tuple[str, ...]:
        if not self.subfolder:
            return self.required_files
        return tuple(f"{self.subfolder}/{name}" for name in self.required_files)

    @property
    def storage_path(self) -> Path:
        """Where the model is, or will be, kept on disk."""
        if self.ref.folder is not None:
            return self.ref.folder
        loaded = self.load_path
        if loaded is not None and self.subfolder:
            return loaded
        return hub_cache_dir(self.ref.repo or "")


def _folder_complete(folder: Path, required_files: tuple[str, ...]) -> bool:
    for rel in required_files:
        try:
            if (folder / rel).stat().st_size <= 0:
                return False
        except OSError:
            return False
    return True


def whisperkit_model_folder(model: str) -> str:
    """Folder name of a WhisperKit model inside the shared repo."""
    name = model.strip()
    if "_whisper-" in name or name.startswith("distil-whisper_"):
        return name
    return WHISPERKIT_MODEL_PREFIX + name


def _slug(text: str) -> str:
    import re

    return re.sub(r"[^A-Za-z0-9._-]+", "-", text.rsplit("/", 1)[-1]).strip("-") or "model"


def _configured_model(engine_id: str) -> str:
    try:
        from ..config import get_config

        cfg = get_config()
        if engine_id == "parakeet_v3":
            return str(cfg.parakeet.model)
        if engine_id == "qwen3_asr":
            return str(cfg.qwen3_asr.model)
        if engine_id == "mlx":
            return str(cfg.mlx.model)
        if engine_id == "whisperkit":
            return str(cfg.whisper.model)
    except Exception:
        pass
    return {
        "parakeet_v3": DEFAULT_PARAKEET_MODEL,
        "qwen3_asr": DEFAULT_QWEN3_ASR_MODEL,
        "mlx": DEFAULT_MLX_MODEL,
        "whisperkit": "large-v3-v20240930_626MB",
    }.get(engine_id, "")


def engine_model_spec(engine_id: str, model: str | None = None) -> ModelSpec | None:
    """Describe the model an engine is set to use.

    Returns None for engines that do not manage their own weights. Raises
    ValueError when the model setting is not a repo id or a folder path.
    """
    if engine_id not in MANAGED_ENGINES:
        return None
    value = (model or _configured_model(engine_id)).strip()

    if engine_id == "parakeet_v3":
        ref = parse_model_ref(value)
        is_default = ref.repo == DEFAULT_PARAKEET_MODEL
        return ModelSpec(
            engine_id=engine_id,
            label="Parakeet-TDT v3" if is_default else f"Parakeet ({_slug(value)})",
            ref=ref,
            allow_patterns=None,
            required_files=("config.json", "model.safetensors"),
            warm_sentinel=".parakeet_v3_warmed" if is_default else f".parakeet_{_slug(value)}_warmed",
            approx_bytes=int(2.4 * GB) if is_default else None,
        )

    if engine_id == "qwen3_asr":
        ref = parse_model_ref(value)
        approx = None
        if ref.repo is not None:
            for known in QWEN3_ASR_MODELS:
                if known.id.casefold() == ref.repo.casefold():
                    approx = known.approx_bytes
        return ModelSpec(
            engine_id=engine_id,
            label=f"Qwen3-ASR ({_slug(value)})",
            ref=ref,
            allow_patterns=None,
            required_files=("config.json", "model.safetensors"),
            warm_sentinel=qwen3_warm_sentinel_name(value),
            legacy_warm_sentinels=(".qwen3_warmed",) if value == DEFAULT_QWEN3_ASR_MODEL else (),
            approx_bytes=approx,
        )

    if engine_id == "whisperkit":
        import re

        if not re.match(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,80}$", value):
            raise ValueError(f"'{value}' is not a WhisperKit model name.")
        folder = whisperkit_model_folder(value)
        return ModelSpec(
            engine_id=engine_id,
            label=f"WhisperKit ({value})",
            ref=parse_model_ref(WHISPERKIT_REPO),
            allow_patterns=(f"{folder}/*",),
            required_files=WHISPERKIT_REQUIRED,
            warm_sentinel=f".whisperkit_{_slug(value)}_warmed",
            subfolder=folder,
            legacy_path=WHISPERKIT_LEGACY_DIR / folder,
            managed_by="whisperkit",
        )

    catalog = find_mlx_model(value)
    if catalog is not None:
        return ModelSpec(
            engine_id=engine_id,
            label=catalog.name,
            ref=parse_model_ref(catalog.repo),
            allow_patterns=catalog.files,
            required_files=catalog.required,
            warm_sentinel=f".mlx_{_slug(catalog.id)}_warmed",
            approx_bytes=catalog.approx_bytes,
            subfolder=catalog.subfolder,
        )
    ref = parse_model_ref(value)
    return ModelSpec(
        engine_id=engine_id,
        label=_slug(value),
        ref=ref,
        allow_patterns=None,
        required_files=("config.json",),
        warm_sentinel=f".mlx_{_slug(value)}_warmed",
    )


def kokoro_model_spec(model: str | None = None) -> ModelSpec:
    value = (model or DEFAULT_KOKORO_MODEL).strip() or DEFAULT_KOKORO_MODEL
    return ModelSpec(
        engine_id="kokoro_tts",
        label="Kokoro voice",
        ref=parse_model_ref(value),
        allow_patterns=None,
        required_files=("config.json", "kokoro-v1_0.safetensors"),
        warm_sentinel=".kokoro_warmed",
        approx_bytes=int(0.35 * GB),
    )


DEFAULT_PHONON_MODEL = "gradium/phonon-31m-en"
PHONON_VOICES_REPO = "gradium/phonon-voices"
DEFAULT_MING_MODEL = "mlx-community/Ming-3.0-tts-0.5B-bf16"


def phonon_model_spec(model: str | None = None) -> ModelSpec:
    value = (model or DEFAULT_PHONON_MODEL).strip() or DEFAULT_PHONON_MODEL
    return ModelSpec(
        engine_id="phonon_tts",
        label="Phonon voice",
        ref=parse_model_ref(value),
        # The 8-bit weights are what the runtime loads; the other formats in
        # the repo are not needed.
        allow_patterns=("config.json", "model.q8.gguf", "tokenizer.json", "default-voice.safetensors", "LICENSE"),
        required_files=("config.json", "model.q8.gguf", "tokenizer.json"),
        warm_sentinel=".phonon_warmed",
        approx_bytes=int(0.065 * GB),
    )


def phonon_voices_spec() -> ModelSpec:
    return ModelSpec(
        engine_id="phonon_voices",
        label="Phonon voices",
        ref=parse_model_ref(PHONON_VOICES_REPO),
        allow_patterns=("voices.jsonl", "voices/*.safetensors", "README.md"),
        required_files=("voices.jsonl",),
        warm_sentinel=".phonon_voices_warmed",
        approx_bytes=int(0.045 * GB),
    )


def ming_model_spec(model: str | None = None) -> ModelSpec:
    value = (model or DEFAULT_MING_MODEL).strip() or DEFAULT_MING_MODEL
    return ModelSpec(
        engine_id="ming_tts",
        label="Ming-3.0 voice",
        ref=parse_model_ref(value),
        allow_patterns=None,
        required_files=("config.json", "model.safetensors", "campplus.safetensors", "tokenizer.json"),
        warm_sentinel=".ming_warmed",
        approx_bytes=int(2.8 * GB),
    )


def tts_model_specs(provider: str, model: str | None = None) -> list[ModelSpec]:
    """Every download a voice model needs, in the order to fetch them."""
    if provider == "phonon":
        return [phonon_model_spec(model), phonon_voices_spec()]
    if provider == "ming":
        return [ming_model_spec(model)]
    return [kokoro_model_spec(model)]


def tts_status(provider: str, model: str | None = None) -> dict:
    """Disk status of a voice model, its voice files included."""
    try:
        specs = tts_model_specs(provider, model)
    except ValueError as exc:
        return {
            "downloaded": False,
            "download_status": "invalid",
            "size_mb": None,
            "cache_dir": None,
            "can_download": False,
            "message": str(exc),
        }
    statuses = [model_spec_status(spec) for spec in specs]
    combined = dict(statuses[0])
    missing = next((s for s in statuses if not s.get("downloaded")), None)
    if missing is not None:
        for key in ("downloaded", "download_status", "message", "can_download"):
            if key in missing:
                combined[key] = missing[key]
    sizes = [s.get("size_mb") for s in statuses if s.get("size_mb")]
    combined["size_mb"] = round(sum(sizes), 1) if sizes else combined.get("size_mb")
    estimate = sum(spec.approx_bytes or 0 for spec in specs)
    if estimate:
        combined["download_size_bytes"] = estimate
    return combined


def _remote_status() -> dict:
    """Status for the remote engine: nothing on disk, so report where it points."""
    from .remote_support import api_key_for, try_resolve_endpoint

    base = {
        "downloaded": False,
        "download_status": "remote",
        "size_mb": None,
        "warmed": False,
        "cache_dir": None,
        "hf_repo": None,
        "managed_by": "remote",
        "removable": False,
        "available": True,
        "configured": False,
        "has_key": False,
        "host": None,
        "model": None,
        "location": None,
        "location_label": None,
        "message": None,
    }
    try:
        from ..config import get_config

        cfg = get_config().remote
    except Exception:
        base["message"] = "Settings could not be read."
        return base
    model = str(cfg.model).strip()
    base["model"] = model or None
    if not str(cfg.base_url).strip():
        base["message"] = "Not set up. Add a server address and a model."
        return base
    endpoint, error = try_resolve_endpoint(str(cfg.base_url))
    if endpoint is None:
        base["message"] = error
        return base
    key, _source = api_key_for(endpoint)
    base.update(
        host=endpoint.host,
        location=endpoint.location,
        location_label=endpoint.location_label,
        has_key=bool(key),
    )
    if not model:
        base["message"] = "Choose the model the server should use."
        return base
    base["configured"] = True
    # "downloaded" drives the generic ready/use affordances in every client.
    base["downloaded"] = True
    if endpoint.is_off_device:
        base["message"] = f"Recordings are sent to {endpoint.host}."
    else:
        base["message"] = "Runs in another app on this Mac."
    return base


def _dir_size_bytes(path: Path) -> int:
    """Bytes on disk under a folder."""
    return dir_size_bytes(path)


def _bytes_to_mb(n: int) -> int:
    if n <= 0:
        return 0
    return max(1, int(math.ceil(n / (1024 * 1024))))


def _linked_size_bytes(path: Path) -> int:
    """Bytes of the files under a folder, following links into the blob store."""
    import os

    total = 0
    for root, _dirs, files in os.walk(path, followlinks=False):
        for name in files:
            try:
                total += os.stat(os.path.join(root, name)).st_size
            except OSError:
                continue
    return total


def hf_cache_dir_name(hf_repo: str) -> str:
    """Return Hugging Face's cache folder name for a repo id."""
    return "models--" + hf_repo.replace("/", "--")


def model_spec_status(spec: ModelSpec) -> dict:
    """Disk status for any managed model (an engine's, or the Kokoro voice)."""
    storage = spec.storage_path
    load_path = spec.load_path
    downloaded = load_path is not None
    is_folder = spec.ref.is_folder
    if spec.subfolder:
        # One model inside a shared repo: count its own files only (they are
        # links into the shared blob store, so follow them).
        size_bytes = _linked_size_bytes(load_path) if load_path is not None else 0
    else:
        size_bytes = dir_size_bytes(storage) if storage.exists() else 0
    message = None

    if is_folder:
        if downloaded:
            download_status = "downloaded"
        else:
            download_status = "folder_missing"
            message = (
                f"No folder at {storage}."
                if not storage.is_dir()
                else "That folder has no model files (config.json and weights)."
            )
    elif downloaded:
        download_status = "downloaded"
    else:
        # Bookkeeping files alone (a few KB) are not a partial download.
        download_status = "partial" if size_bytes > 1024 * 1024 else "missing"

    download_size = None
    if not downloaded and not is_folder and spec.repo:
        plan = cached_plan(spec.repo, spec.allow_patterns)
        if plan is not None:
            download_size = plan.missing_bytes
        elif spec.approx_bytes:
            download_size = max(0, spec.approx_bytes - size_bytes)

    warmed_paths = [MODEL_DIR / spec.warm_sentinel]
    warmed_paths.extend(MODEL_DIR / name for name in spec.legacy_warm_sentinels)
    return {
        "downloaded": downloaded,
        "download_status": download_status,
        "size_mb": _bytes_to_mb(size_bytes),
        "warmed": downloaded and any(path.exists() for path in warmed_paths),
        "cache_dir": str(storage),
        "hf_repo": spec.repo,
        "managed_by": spec.managed_by,
        "source": "folder" if is_folder else "hub",
        "can_download": not is_folder,
        "download_size_bytes": download_size,
        "removable": downloaded and not is_folder,
        "model_label": spec.label,
        "message": message,
    }


def engine_model_status(engine_id: str, hf_repo: str | None = None) -> dict:
    """Return cache status for a single engine.

    Keys:
      downloaded: bool -- weights present on disk
      size_mb:    int|None -- megabytes used (None if unknown)
      warmed:     bool -- MLX graph cache primed (sentinel file exists)
      cache_dir:  str|None -- absolute path to the HF cache folder
      hf_repo:    str|None -- which HF repo the engine uses
    """
    if engine_id == "remote":
        return _remote_status()

    if engine_id == "apple_speech":
        from .apple_speech import apple_speech_model_status

        native = apple_speech_model_status()
        availability = str(native.get("availability") or "unavailable")
        installed = availability == "installed" and native.get("installed") is True
        return {
            "downloaded": installed,
            "download_status": availability,
            "size_mb": None,
            "warmed": installed,
            "cache_dir": None,
            "hf_repo": None,
            "managed_by": "apple",
            "available": availability != "unavailable",
            "removable": installed,
            "locale": native.get("locale"),
            "message": native.get("message"),
        }

    try:
        spec = engine_model_spec(engine_id, hf_repo)
    except ValueError as exc:
        return {
            "downloaded": False,
            "download_status": "invalid",
            "size_mb": None,
            "warmed": False,
            "cache_dir": None,
            "hf_repo": None,
            "managed_by": "local",
            "can_download": False,
            "removable": False,
            "message": str(exc),
        }
    if spec is None:
        return {
            "downloaded": False,
            "size_mb": None,
            "warmed": False,
            "cache_dir": None,
            "hf_repo": None,
        }
    return model_spec_status(spec)


_DOWNLOAD_LOCKS: dict[str, threading.Lock] = {}
_DOWNLOAD_LOCKS_GUARD = threading.Lock()


def _download_lock(key: str) -> threading.Lock:
    with _DOWNLOAD_LOCKS_GUARD:
        return _DOWNLOAD_LOCKS.setdefault(key, threading.Lock())


def ensure_model_spec_cached(
    spec: ModelSpec,
    *,
    cancel_event: threading.Event | None = None,
    on_progress: ProgressCallback | None = None,
    repair: bool = False,
) -> Path:
    """Make sure a model is on disk and return the folder to load it from.

    Downloads what is missing. Raises DownloadError (worded for the user)
    when the model cannot be made available.

    ``repair`` asks the Hub again even when the model looks present, so a
    file that was cut short on disk is fetched again.
    """
    path = spec.load_path
    if path is not None and not repair:
        return path
    # A repair compares the copy on disk with the exact commit it came from,
    # so a newer upload on the Hub is not mistaken for damage. Copies outside
    # the managed cache (your own folder, an older version's folder) are not
    # ours to fetch again.
    revision = snapshot_commit(path) if repair else None
    if repair and path is not None and revision is None:
        return path
    if spec.ref.is_folder or not spec.repo:
        folder = spec.storage_path
        if not folder.is_dir():
            raise DownloadError(f"There is no folder at {folder}.", "not_found")
        raise DownloadError(
            f"The folder {folder} has no model files (config.json and weights).",
            "not_found",
        )
    # One download per repo at a time: a second caller waits and then finds
    # the files already there instead of racing the first one.
    with _download_lock(spec.repo):
        path = spec.load_path
        if path is not None and not repair:
            return path
        if repair:
            forget_plan(spec.repo)
        extra = {"revision": revision} if revision else {}
        download_model(
            spec.repo,
            allow_patterns=spec.allow_patterns,
            label=spec.label,
            cancel_event=cancel_event,
            on_progress=on_progress,
            **extra,
        )
    path = spec.load_path
    if path is None:
        raise DownloadError(
            f"{spec.label} downloaded, but its files are not usable. Remove it and try again.",
            "other",
        )
    return path


def ensure_engine_model_cached(
    engine_id: str,
    hf_repo: str | None = None,
    *,
    cancel_event: threading.Event | None = None,
    on_progress: ProgressCallback | None = None,
) -> Path | None:
    """Download a managed engine's model if it is missing or partial.

    Returns the folder to load from, or None for engines that do not manage
    their own weights.
    """
    try:
        spec = engine_model_spec(engine_id, hf_repo)
    except ValueError as exc:
        raise DownloadError(str(exc), "not_found") from None
    if spec is None:
        return None
    return ensure_model_spec_cached(spec, cancel_event=cancel_event, on_progress=on_progress)


def engine_model_load_path(engine_id: str, hf_repo: str | None = None) -> Path | None:
    """Where an engine's model can be loaded from right now, without network."""
    try:
        spec = engine_model_spec(engine_id, hf_repo)
    except ValueError:
        return None
    return spec.load_path if spec is not None else None


def mark_engine_model_warmed(engine_id: str, hf_repo: str | None = None) -> bool:
    """Persist that the selected managed model completed runtime warm-up."""
    try:
        spec = engine_model_spec(engine_id, hf_repo)
    except ValueError:
        return False
    if spec is None:
        return False
    try:
        MODEL_DIR.mkdir(parents=True, exist_ok=True)
        (MODEL_DIR / spec.warm_sentinel).touch()
        return True
    except OSError:
        return False


def all_engine_statuses(active_id: str | None) -> dict[str, dict]:
    """Return a mapping of engine_id → status dict, including `active` flag."""
    from . import ENGINE_REGISTRY
    out: dict[str, dict] = {}
    for engine_id, info in ENGINE_REGISTRY.items():
        status = engine_model_status(engine_id)
        # Every engine says where its model runs. Only the remote engine can
        # be anywhere other than this Mac.
        if not status.get("location"):
            if engine_id != "remote":
                status["location"] = "this_mac"
                status["location_label"] = "This Mac"
        status["id"] = engine_id
        status["name"] = info.name
        status["description"] = info.description
        status["active"] = (engine_id == active_id)
        out[engine_id] = status
    return out


def remove_engine_cache(engine_id: str) -> bool:
    """Delete the on-disk weights + warm sentinel for an engine. Returns True if anything removed."""
    if engine_id == "remote":
        # Nothing is stored on disk for a remote model.
        return False

    if engine_id == "apple_speech":
        from .apple_speech import AppleSpeechEngine

        engine = AppleSpeechEngine()
        status = engine_model_status(engine_id)
        if not status.get("downloaded", False):
            return False
        if not engine.release():
            raise RuntimeError(engine.last_error or "Apple speech model reservation could not be released.")
        return True

    try:
        spec = engine_model_spec(engine_id)
    except ValueError:
        return False
    if spec is None:
        return False
    return remove_model_spec(spec)


def remove_model_spec(spec: ModelSpec) -> bool:
    """Delete a managed model's files. A user's own folder is never touched."""
    removed = False
    if spec.legacy_path is not None and spec.legacy_path.is_dir():
        shutil.rmtree(spec.legacy_path, ignore_errors=True)
        removed = True
    if spec.repo and not spec.ref.is_folder:
        if spec.subfolder:
            removed = remove_snapshot_subfolder(spec.repo, spec.subfolder) or removed
        else:
            removed = remove_cached_repo(spec.repo) or removed
    for name in (spec.warm_sentinel, *spec.legacy_warm_sentinels):
        marker = MODEL_DIR / name
        if marker.exists():
            try:
                marker.unlink()
                removed = True
            except OSError:
                pass
    return removed


def models_free_disk_bytes() -> int:
    """Free space on the volume that holds downloaded models."""
    return free_disk_bytes()


def mlx_catalog_statuses() -> list[dict]:
    """The model library catalog with what is on disk, for model pickers."""
    selected = find_mlx_model(_configured_model("mlx"))
    out: list[dict] = []
    for model in MLX_MODELS:
        spec = engine_model_spec("mlx", model.id)
        status = model_spec_status(spec) if spec is not None else {}
        out.append({
            "id": model.id,
            "name": model.name,
            "summary": model.summary,
            "languages": model.languages,
            "license": model.license,
            "approx_bytes": model.approx_bytes,
            "needs_language": model.needs_language,
            "supports_clean_mode": model.supports_clean_mode,
            "supports_hints": model.supports_hints,
            "downloaded": bool(status.get("downloaded", False)),
            "download_status": status.get("download_status"),
            "size_mb": status.get("size_mb"),
            "download_size_bytes": status.get("download_size_bytes"),
            "selected": selected is not None and selected.id == model.id,
        })
    return out


def qwen3_catalog_statuses() -> list[dict]:
    """The Qwen3-ASR variants with what is on disk, for the variant picker."""
    selected = _configured_model("qwen3_asr")
    out: list[dict] = []
    for model in QWEN3_ASR_MODELS:
        spec = engine_model_spec("qwen3_asr", model.id)
        status = model_spec_status(spec) if spec is not None else {}
        out.append({
            "id": model.id,
            "label": model.label,
            "approx_bytes": model.approx_bytes,
            "downloaded": bool(status.get("downloaded", False)),
            "download_status": status.get("download_status"),
            "size_mb": status.get("size_mb"),
            "download_size_bytes": status.get("download_size_bytes"),
            "selected": model.id.casefold() == selected.casefold(),
        })
    return out


def kokoro_status(model: str | None = None) -> dict:
    """Disk status of the text-to-speech voice model."""
    try:
        spec = kokoro_model_spec(model)
    except ValueError as exc:
        return {
            "downloaded": False,
            "download_status": "invalid",
            "size_mb": None,
            "cache_dir": None,
            "can_download": False,
            "message": str(exc),
        }
    return model_spec_status(spec)
