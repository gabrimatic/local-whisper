# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Where models live on disk, and how they get there.

One module answers three questions for every downloadable model:

  - Where is it?  A model reference is either a Hugging Face repo id, kept in
    the managed cache under ``~/.whisper/models``, or a folder the user put
    the files in themselves.
  - Is it complete?  A cache folder existing is not enough: Hugging Face
    creates it before the first byte arrives.
  - How does it get here?  ``download_model`` checks free space first, can be
    cancelled at any byte, continues partial files, verifies checksums,
    retries what is worth retrying and explains what is not.
"""

from __future__ import annotations

import concurrent.futures
import errno
import fcntl
import fnmatch
import hashlib
import os
import re
import shutil
import threading
import time
from collections.abc import Callable, Iterable, Sequence
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import quote

MODEL_DIR = Path.home() / ".whisper" / "models"

# Space kept free beyond the download itself, so a model never fills the disk.
FREE_SPACE_MARGIN_BYTES = 1024 * 1024 * 1024
MAX_ATTEMPTS = 5
_PROGRESS_INTERVAL_SECONDS = 0.5
_REPO_ID_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,95}/[A-Za-z0-9][A-Za-z0-9._-]{0,95}$")

ProgressCallback = Callable[["DownloadProgress"], None]


class DownloadError(RuntimeError):
    """A download could not finish. The message is written for the user."""

    def __init__(self, message: str, kind: str = "other"):
        super().__init__(message)
        self.kind = kind


class DownloadCanceled(DownloadError):
    def __init__(self):
        super().__init__("Download canceled.", "canceled")


@dataclass(frozen=True)
class ModelRef:
    """A parsed model setting: a Hugging Face repo id or a local folder."""

    raw: str
    repo: str | None = None
    folder: Path | None = None

    @property
    def is_folder(self) -> bool:
        return self.folder is not None


@dataclass(frozen=True)
class DownloadPlan:
    repo: str
    total_bytes: int
    missing_bytes: int
    missing_files: int


@dataclass(frozen=True)
class DownloadProgress:
    done_bytes: int
    total_bytes: int
    speed_bps: float
    eta_seconds: int | None
    attempt: int


def looks_like_path(value: str) -> bool:
    text = value.strip()
    return text.startswith(("/", "~", "./", "../")) or text in (".", "..")


def parse_model_ref(value: str) -> ModelRef:
    """Interpret a model setting. Raises ValueError with a usable sentence."""
    text = (value or "").strip()
    if not text:
        raise ValueError("The model name is empty.")
    if looks_like_path(text):
        folder = Path(text).expanduser()
        return ModelRef(raw=text, folder=folder)
    if not _REPO_ID_RE.match(text):
        raise ValueError(
            f"'{text}' is not a Hugging Face model name (owner/name) or a folder path."
        )
    return ModelRef(raw=text, repo=text)


def hub_cache_dir(repo: str) -> Path:
    """The managed cache folder for a Hugging Face repo."""
    return MODEL_DIR / ("models--" + repo.replace("/", "--"))


def dir_size_bytes(path: Path) -> int:
    """Bytes on disk under a folder. Symlinks are not followed, so the
    Hugging Face cache layout (snapshots linking into blobs) counts once."""
    total = 0
    try:
        for root, _dirs, files in os.walk(path, followlinks=False):
            for name in files:
                try:
                    stat = os.lstat(os.path.join(root, name))
                except OSError:
                    continue
                if not os.path.islink(os.path.join(root, name)):
                    total += stat.st_size
    except OSError:
        return total
    return total


def _folder_has(folder: Path, required_files: Iterable[str]) -> bool:
    for rel in required_files:
        candidate = folder / rel
        try:
            if not candidate.is_file() or candidate.stat().st_size <= 0:
                return False
        except OSError:
            return False
    return True


def snapshot_path(repo: str, required_files: Sequence[str]) -> Path | None:
    """The newest complete snapshot of a cached repo, or None."""
    snapshots = hub_cache_dir(repo) / "snapshots"
    try:
        candidates = [p for p in snapshots.iterdir() if p.is_dir()]
    except OSError:
        return None
    candidates.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    for snapshot in candidates:
        if _folder_has(snapshot, required_files):
            return snapshot
    return None


def local_model_path(ref: ModelRef, required_files: Sequence[str]) -> Path | None:
    """Where a usable copy of the model is on disk right now, or None."""
    if ref.folder is not None:
        if ref.folder.is_dir() and _folder_has(ref.folder, required_files):
            return ref.folder
        return None
    if ref.repo is None:
        return None
    return snapshot_path(ref.repo, required_files)


def free_disk_bytes(path: Path | None = None) -> int:
    """Free bytes on the volume that holds the model cache."""
    target = path or MODEL_DIR
    probe = target
    while not probe.exists() and probe != probe.parent:
        probe = probe.parent
    try:
        return int(shutil.disk_usage(probe).free)
    except OSError:
        return 0


def format_bytes(count: int) -> str:
    value = float(max(0, count))
    if value >= 1024 ** 3:
        return f"{value / 1024 ** 3:.1f} GB"
    if value >= 1024 ** 2:
        return f"{value / 1024 ** 2:.0f} MB"
    return f"{max(1, int(value / 1024))} KB"


# ---------------------------------------------------------------------------
# Hugging Face access
# ---------------------------------------------------------------------------
#
# Files are fetched with plain HTTP range requests into the standard
# Hugging Face cache layout (blobs/, snapshots/<commit>/, refs/main), so every
# runtime and tool that understands that layout keeps working. The transfer
# is written here rather than delegated because a download must survive being
# cancelled, a dropped connection and a restart of the service: the partial
# file has a stable name and the next attempt continues from its last byte.

_USER_AGENT = "local-whisper"
_CONNECT_TIMEOUT = 15
_READ_TIMEOUT = 45
_CHUNK_BYTES = 1024 * 1024
_PARALLEL_BELOW_BYTES = 16 * 1024 * 1024
_PARALLEL_FILES = 4
_SKIP_FILES = frozenset({".gitattributes"})


def hub_endpoint() -> str:
    """Base URL of the Hub. HF_ENDPOINT selects a mirror."""
    return (os.environ.get("HF_ENDPOINT") or "https://huggingface.co").rstrip("/")


def _hub_headers() -> dict[str, str]:
    headers = {"User-Agent": _USER_AGENT}
    token = (os.environ.get("HF_TOKEN") or "").strip()
    if token:
        headers["Authorization"] = f"Bearer {token}"
    return headers


@dataclass(frozen=True)
class RemoteFile:
    path: str
    size: int
    blob_id: str       # cache blob name: sha256 for large files, git id otherwise
    sha256: str | None


@dataclass(frozen=True)
class RepoListing:
    repo: str
    commit: str
    files: tuple[RemoteFile, ...]
    gated: bool


def _friendly(kind: str, label: str, detail: str = "") -> str:
    if kind == "network":
        return f"{label} could not be downloaded. Check your internet connection and try again."
    if kind == "gated":
        return (
            f"{label} needs an approved Hugging Face account before it can be "
            "downloaded. Choose another model."
        )
    if kind == "not_found":
        return f"{label} was not found on Hugging Face. Check the model name."
    if kind == "disk_full":
        return f"The disk filled up while downloading {label}. Free some space and try again."
    if kind == "corrupt":
        return f"{label} arrived damaged twice in a row. Try again later."
    tail = f" ({detail})" if detail else ""
    return f"{label} could not be downloaded{tail}."


def _matches(path: str, patterns: Sequence[str] | None) -> bool:
    if path in _SKIP_FILES:
        return False
    if not patterns:
        return True
    return any(fnmatch.fnmatchcase(path, pattern) for pattern in patterns)


def _network_error(exc: Exception) -> DownloadError:
    return DownloadError(" ".join(str(exc).split())[:200], "network")


def list_repo(
    repo: str,
    allow_patterns: Sequence[str] | None = None,
    revision: str | None = None,
) -> RepoListing:
    """Ask the Hub for a repo's files. Needs the network.

    Without ``revision`` this is the repo's current commit. With a commit id
    it is that exact version, which is what a copy already on disk has to be
    compared with.
    """
    import requests

    url = f"{hub_endpoint()}/api/models/{repo}"
    if revision:
        url += f"/revision/{quote(revision)}"
    try:
        response = requests.get(
            url,
            params={"blobs": "true"},
            headers=_hub_headers(),
            timeout=(_CONNECT_TIMEOUT, _READ_TIMEOUT),
        )
    except requests.exceptions.RequestException as exc:
        raise _network_error(exc) from None
    status = response.status_code
    if status in (401, 404):
        # The Hub answers 401 for a repo that does not exist when no token is sent.
        raise DownloadError("no such model", "not_found")
    if status == 403:
        raise DownloadError("access denied", "gated")
    if status == 429 or status >= 500:
        raise DownloadError(f"server answered {status}", "network")
    if status != 200:
        raise DownloadError(f"server answered {status}", "other")
    try:
        body = response.json()
    except ValueError:
        raise DownloadError("unreadable answer from the server", "network") from None
    commit = str(body.get("sha") or "")
    if not re.match(r"^[0-9a-f]{40}$", commit):
        raise DownloadError("unreadable answer from the server", "network")
    files: list[RemoteFile] = []
    for sibling in body.get("siblings") or []:
        path = str(sibling.get("rfilename") or "")
        # Never write outside the snapshot folder, whatever the server says.
        if not path or path.startswith("/") or ".." in Path(path).parts:
            continue
        if not _matches(path, allow_patterns):
            continue
        lfs = sibling.get("lfs") if isinstance(sibling.get("lfs"), dict) else None
        sha256 = str(lfs.get("sha256")) if lfs and lfs.get("sha256") else None
        blob_id = sha256 or str(sibling.get("blobId") or "")
        if not re.match(r"^[0-9a-f]{40,64}$", blob_id):
            continue
        size = int((lfs or {}).get("size") or sibling.get("size") or 0)
        files.append(RemoteFile(path=path, size=size, blob_id=blob_id, sha256=sha256))
    if not files:
        raise DownloadError("the model has no files to download", "not_found")
    gated = bool(body.get("gated")) and not os.environ.get("HF_TOKEN")
    return RepoListing(repo=repo, commit=commit, files=tuple(files), gated=gated)


# ---------------------------------------------------------------------------
# Planning
# ---------------------------------------------------------------------------

_PLAN_CACHE: dict[tuple[str, tuple[str, ...]], tuple[float, DownloadPlan]] = {}
_PLAN_CACHE_LOCK = threading.Lock()
_PLAN_TTL_SECONDS = 600.0


def _blob_path(repo: str, remote: RemoteFile) -> Path:
    return hub_cache_dir(repo) / "blobs" / remote.blob_id


def _blob_complete(repo: str, remote: RemoteFile) -> bool:
    try:
        return _blob_path(repo, remote).stat().st_size == remote.size
    except OSError:
        return False


def _plan_from_listing(listing: RepoListing) -> DownloadPlan:
    total = sum(f.size for f in listing.files)
    missing = [f for f in listing.files if not _blob_complete(listing.repo, f)]
    return DownloadPlan(
        repo=listing.repo,
        total_bytes=total,
        missing_bytes=sum(f.size for f in missing),
        missing_files=len(missing),
    )


def plan_download(
    repo: str,
    allow_patterns: Sequence[str] | None = None,
    *,
    label: str | None = None,
    use_cache: bool = True,
    revision: str | None = None,
) -> DownloadPlan:
    """Ask the Hub which files are still missing and how large they are.

    Needs the network. Raises DownloadError when the Hub cannot be asked.
    ``revision`` checks against one commit instead of the repo's newest; that
    answer is never cached.
    """
    key = (repo, tuple(allow_patterns or ()))
    now = time.monotonic()
    if use_cache and not revision:
        with _PLAN_CACHE_LOCK:
            cached = _PLAN_CACHE.get(key)
        if cached and now - cached[0] < _PLAN_TTL_SECONDS:
            return cached[1]
    name = label or repo
    try:
        listing = list_repo(repo, allow_patterns, revision)
    except DownloadError as exc:
        raise DownloadError(_friendly(exc.kind, name, str(exc)), exc.kind) from None
    if listing.gated:
        raise DownloadError(_friendly("gated", name), "gated")
    plan = _plan_from_listing(listing)
    if not revision:
        with _PLAN_CACHE_LOCK:
            _PLAN_CACHE[key] = (now, plan)
    return plan


def snapshot_commit(path: Path | None) -> str | None:
    """The commit id of the cache snapshot a model folder belongs to, if any."""
    if path is None:
        return None
    for folder in (path, *path.parents):
        if folder.parent.name == "snapshots" and re.match(r"^[0-9a-f]{40}$", folder.name):
            return folder.name
    return None


def forget_plan(repo: str) -> None:
    """Drop cached plans for a repo after its files changed on disk."""
    with _PLAN_CACHE_LOCK:
        for key in [k for k in _PLAN_CACHE if k[0] == repo]:
            _PLAN_CACHE.pop(key, None)


def cached_plan(repo: str, allow_patterns: Sequence[str] | None = None) -> DownloadPlan | None:
    """A recent plan if one is in memory. Never touches the network."""
    with _PLAN_CACHE_LOCK:
        cached = _PLAN_CACHE.get((repo, tuple(allow_patterns or ())))
    if cached and time.monotonic() - cached[0] < _PLAN_TTL_SECONDS:
        return cached[1]
    return None


# ---------------------------------------------------------------------------
# Downloading
# ---------------------------------------------------------------------------

def check_free_space(missing_bytes: int, label: str) -> None:
    """Refuse a download that would not fit, before any byte is fetched."""
    if missing_bytes <= 0:
        return
    free = free_disk_bytes()
    needed = missing_bytes + FREE_SPACE_MARGIN_BYTES
    if free < needed:
        raise DownloadError(
            f"Not enough free space for {label}: it needs {format_bytes(missing_bytes)} "
            f"and this Mac has {format_bytes(free)} free. Free up at least "
            f"{format_bytes(needed - free)} and try again.",
            "disk_full",
        )


class _Meter:
    """Turns byte counts into throttled progress callbacks with speed and ETA."""

    def __init__(self, total: int, done: int, on_progress: ProgressCallback | None):
        self.total = total
        self.done = done
        self.attempt = 1
        self._on_progress = on_progress
        self._last_emit = 0.0
        self._window: list[tuple[float, int]] = []
        # Small files download on several threads at once.
        self._lock = threading.Lock()

    def add(self, count: int) -> None:
        with self._lock:
            self.done += count
        self.emit()

    def emit(self, force: bool = False) -> None:
        with self._lock:
            self._emit_locked(force)

    def _emit_locked(self, force: bool) -> None:
        now = time.monotonic()
        if not force and now - self._last_emit < _PROGRESS_INTERVAL_SECONDS:
            return
        self._last_emit = now
        self._window.append((now, self.done))
        while len(self._window) > 2 and now - self._window[0][0] > 8.0:
            self._window.pop(0)
        speed = 0.0
        first_time, first_done = self._window[0]
        if now > first_time:
            speed = max(0.0, (self.done - first_done) / (now - first_time))
        eta = None
        if speed > 1024 and self.total > self.done:
            eta = int((self.total - self.done) / speed)
        if self._on_progress is None:
            return
        try:
            self._on_progress(
                DownloadProgress(min(self.done, self.total), self.total, speed, eta, self.attempt)
            )
        except Exception:
            pass


class _StopFlag:
    """Looks like a threading.Event to the file fetcher, backed by a callable."""

    def __init__(self, is_set: Callable[[], bool]):
        self._is_set = is_set

    def is_set(self) -> bool:
        return self._is_set()


def _partial_path(repo: str, remote: RemoteFile) -> Path:
    return hub_cache_dir(repo) / "blobs" / f"{remote.blob_id}.part"


def _sha256_of(path: Path, cancel) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        while True:
            if cancel.is_set():
                raise DownloadCanceled()
            chunk = handle.read(4 * _CHUNK_BYTES)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def _fetch_file(
    listing: RepoListing,
    remote: RemoteFile,
    cancel,
    meter: _Meter,
) -> None:
    """Download one file into the cache, continuing a partial one if present."""
    import requests

    blob = _blob_path(listing.repo, remote)
    part = _partial_path(listing.repo, remote)
    blob.parent.mkdir(parents=True, exist_ok=True)

    have = 0
    try:
        have = part.stat().st_size
    except OSError:
        have = 0
    if have > remote.size:
        part.unlink(missing_ok=True)
        have = 0

    url = f"{hub_endpoint()}/{listing.repo}/resolve/{listing.commit}/{quote(remote.path)}"
    if have < remote.size or remote.size == 0:
        headers = _hub_headers()
        if have > 0:
            headers["Range"] = f"bytes={have}-"
        try:
            with requests.get(
                url,
                headers=headers,
                stream=True,
                timeout=(_CONNECT_TIMEOUT, _READ_TIMEOUT),
            ) as response:
                status = response.status_code
                if status in (401, 403):
                    raise DownloadError("access denied", "gated")
                if status == 404:
                    raise DownloadError("file not found", "not_found")
                if status == 416:
                    # The partial file no longer matches the server's file.
                    part.unlink(missing_ok=True)
                    meter.add(-have)
                    raise DownloadError("partial file was stale", "network")
                if status == 429 or status >= 500:
                    raise DownloadError(f"server answered {status}", "network")
                if status not in (200, 206):
                    raise DownloadError(f"server answered {status}", "other")
                mode = "ab"
                if status == 200 and have > 0:
                    # The server ignored the range: start this file again.
                    meter.add(-have)
                    have = 0
                    mode = "wb"
                with part.open(mode) as handle:
                    for chunk in response.iter_content(chunk_size=_CHUNK_BYTES):
                        if cancel.is_set():
                            raise DownloadCanceled()
                        if not chunk:
                            continue
                        handle.write(chunk)
                        have += len(chunk)
                        meter.add(len(chunk))
                    handle.flush()
                    os.fsync(handle.fileno())
        except requests.exceptions.RequestException as exc:
            raise _network_error(exc) from None
        except OSError as exc:
            if exc.errno in (errno.ENOSPC, errno.EDQUOT):
                raise DownloadError("disk full", "disk_full") from None
            raise DownloadError(str(exc), "other") from None

    if have != remote.size:
        # A connection that closed early; the partial file is kept.
        raise DownloadError("the connection closed early", "network")
    if remote.sha256 is not None and _sha256_of(part, cancel) != remote.sha256:
        part.unlink(missing_ok=True)
        meter.add(-have)
        raise DownloadError("checksum mismatch", "corrupt")
    os.replace(part, blob)


def _link_snapshot(listing: RepoListing) -> Path:
    """Expose the downloaded blobs as a snapshot folder and point main at it."""
    cache_dir = hub_cache_dir(listing.repo)
    snapshot = cache_dir / "snapshots" / listing.commit
    for remote in listing.files:
        target = snapshot / remote.path
        target.parent.mkdir(parents=True, exist_ok=True)
        relative = os.path.relpath(_blob_path(listing.repo, remote), target.parent)
        try:
            if target.is_symlink() and os.readlink(target) == relative:
                continue
            if target.is_symlink() or target.exists():
                target.unlink()
            os.symlink(relative, target)
        except OSError as exc:
            raise DownloadError(str(exc), "other") from None
    refs = cache_dir / "refs"
    refs.mkdir(parents=True, exist_ok=True)
    (refs / "main").write_text(listing.commit, encoding="utf-8")
    return snapshot


def _sweep_leftovers(repo: str) -> None:
    """Remove dead temp files other download tools leave in the cache."""
    blobs = hub_cache_dir(repo) / "blobs"
    try:
        for entry in blobs.iterdir():
            if entry.name.endswith(".incomplete"):
                entry.unlink(missing_ok=True)
    except OSError:
        pass


def download_model(
    repo: str,
    *,
    allow_patterns: Sequence[str] | None = None,
    label: str | None = None,
    cancel_event: threading.Event | None = None,
    on_progress: ProgressCallback | None = None,
    revision: str | None = None,
) -> DownloadPlan:
    """Download whatever is missing of a repo into the managed cache.

    Safe to call again after a cancel, a failure or a crash: complete files
    are kept and the partial one continues from its last byte. Returns the
    plan that was executed. Raises DownloadCanceled when the cancel event
    fires and DownloadError, worded for the user, for everything else.
    ``revision`` fetches one commit instead of the newest (used to repair
    the copy on disk without moving it to a newer version).
    """
    name = label or repo
    cancel = cancel_event or threading.Event()
    MODEL_DIR.mkdir(parents=True, exist_ok=True)

    try:
        listing = list_repo(repo, allow_patterns, revision)
    except DownloadError as exc:
        raise DownloadError(_friendly(exc.kind, name, str(exc)), exc.kind) from None
    if listing.gated:
        raise DownloadError(_friendly("gated", name), "gated")
    if cancel.is_set():
        raise DownloadCanceled()

    # One writer per repo across processes: the app and `lw` appending to the
    # same partial file would corrupt it.
    lock_handle = _acquire_repo_lock(repo, cancel)
    try:
        return _download_locked(repo, listing, name, cancel, on_progress)
    finally:
        _release_repo_lock(lock_handle)


def _acquire_repo_lock(repo: str, cancel: threading.Event):
    cache_dir = hub_cache_dir(repo)
    cache_dir.mkdir(parents=True, exist_ok=True)
    handle = open(cache_dir / ".download.lock", "w")  # noqa: SIM115
    while True:
        try:
            fcntl.flock(handle.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
            return handle
        except OSError:
            # Another process is downloading this model. Wait for it; when it
            # finishes, most or all files are already here.
            if cancel.wait(1.0):
                handle.close()
                raise DownloadCanceled() from None


def _release_repo_lock(handle) -> None:
    try:
        fcntl.flock(handle.fileno(), fcntl.LOCK_UN)
    except OSError:
        pass
    handle.close()


def _download_locked(
    repo: str,
    listing: RepoListing,
    name: str,
    cancel: threading.Event,
    on_progress: ProgressCallback | None,
) -> DownloadPlan:
    plan = _plan_from_listing(listing)
    _sweep_leftovers(repo)
    pending = [f for f in listing.files if not _blob_complete(repo, f)]
    partial_bytes = 0
    for remote in pending:
        try:
            partial_bytes += min(remote.size, _partial_path(repo, remote).stat().st_size)
        except OSError:
            pass
    check_free_space(max(0, plan.missing_bytes - partial_bytes), name)

    meter = _Meter(
        total=plan.total_bytes,
        done=plan.total_bytes - plan.missing_bytes + partial_bytes,
        on_progress=on_progress,
    )
    meter.emit(force=True)

    # A failure in one file stops the others; the caller's cancel does too.
    stop = threading.Event()

    def _stopped() -> bool:
        return cancel.is_set() or stop.is_set()

    def _fetch_with_retries(remote: RemoteFile) -> None:
        attempt = 1
        corrupt_retries = 0
        while True:
            if _stopped():
                raise DownloadCanceled()
            meter.attempt = max(meter.attempt, attempt)
            try:
                _fetch_file(listing, remote, _StopFlag(_stopped), meter)
                return
            except DownloadCanceled:
                raise
            except DownloadError as exc:
                retryable = exc.kind == "network" or (exc.kind == "corrupt" and corrupt_retries < 1)
                if exc.kind == "corrupt":
                    corrupt_retries += 1
                if not retryable or attempt >= MAX_ATTEMPTS:
                    raise DownloadError(_friendly(exc.kind, name, str(exc)), exc.kind) from None
                attempt += 1
                deadline = time.monotonic() + min(30.0, 2.0 * (2 ** (attempt - 2)))
                while time.monotonic() < deadline:
                    if _stopped():
                        raise DownloadCanceled() from None
                    time.sleep(0.2)

    # Many small files (voices, tokenizers) go a few at a time, since each one
    # is mostly a round trip. Large files go one after another, each using the
    # whole connection.
    small = [f for f in pending if f.size < _PARALLEL_BELOW_BYTES]
    large = [f for f in pending if f.size >= _PARALLEL_BELOW_BYTES]
    first_error: BaseException | None = None
    if len(small) > 1:
        with concurrent.futures.ThreadPoolExecutor(
            max_workers=_PARALLEL_FILES, thread_name_prefix="model-fetch"
        ) as pool:
            futures = [pool.submit(_fetch_with_retries, remote) for remote in small]
            for future in concurrent.futures.as_completed(futures):
                try:
                    future.result()
                except BaseException as exc:  # noqa: BLE001 - first failure wins
                    # Later "canceled" results are only the echo of stop.set().
                    if first_error is None:
                        first_error = exc
                    stop.set()
    else:
        large = small + large
    if first_error is not None:
        if cancel.is_set():
            raise DownloadCanceled()
        raise first_error
    for remote in large:
        _fetch_with_retries(remote)

    _link_snapshot(listing)
    meter.done = plan.total_bytes
    meter.emit(force=True)
    forget_plan(repo)
    return plan


def remove_snapshot_subfolder(repo: str, subfolder: str) -> bool:
    """Delete one subfolder of a cached repo and the blobs only it uses.

    For repos that hold several models side by side: removing one must not
    touch files another model also links to.
    """
    cache_dir = hub_cache_dir(repo)
    snapshots = cache_dir / "snapshots"
    try:
        snapshot_dirs = [p for p in snapshots.iterdir() if p.is_dir()]
    except OSError:
        return False

    def _targets(root: Path) -> set[Path]:
        found: set[Path] = set()
        for base, _dirs, files in os.walk(root, followlinks=False):
            for name in files:
                link = Path(base) / name
                if link.is_symlink():
                    try:
                        found.add((link.parent / os.readlink(link)).resolve())
                    except OSError:
                        continue
        return found

    doomed_dirs = [snap / subfolder for snap in snapshot_dirs if (snap / subfolder).is_dir()]
    if not doomed_dirs:
        return False
    mine: set[Path] = set()
    for folder in doomed_dirs:
        mine |= _targets(folder)
    others: set[Path] = set()
    for snap in snapshot_dirs:
        try:
            entries = list(snap.iterdir())
        except OSError:
            continue
        for entry in entries:
            if entry.name == subfolder:
                continue
            if entry.is_dir():
                others |= _targets(entry)
            elif entry.is_symlink():
                try:
                    others.add((entry.parent / os.readlink(entry)).resolve())
                except OSError:
                    pass
    blobs_root = (cache_dir / "blobs").resolve()
    for folder in doomed_dirs:
        shutil.rmtree(folder, ignore_errors=True)
    for blob in mine - others:
        try:
            if blobs_root in blob.parents:
                blob.unlink(missing_ok=True)
        except OSError:
            pass
    forget_plan(repo)
    return True


def remove_cached_repo(repo: str) -> bool:
    """Delete a repo from the managed cache. Returns True if anything was removed."""
    cache_dir = hub_cache_dir(repo)
    if not cache_dir.is_dir():
        return False
    shutil.rmtree(cache_dir, ignore_errors=True)
    forget_plan(repo)
    return True


__all__ = [
    "FREE_SPACE_MARGIN_BYTES",
    "MODEL_DIR",
    "DownloadCanceled",
    "DownloadError",
    "DownloadPlan",
    "DownloadProgress",
    "ModelRef",
    "cached_plan",
    "check_free_space",
    "dir_size_bytes",
    "download_model",
    "forget_plan",
    "format_bytes",
    "snapshot_commit",
    "free_disk_bytes",
    "hub_cache_dir",
    "hub_endpoint",
    "list_repo",
    "local_model_path",
    "looks_like_path",
    "parse_model_ref",
    "plan_download",
    "remove_cached_repo",
    "remove_snapshot_subfolder",
    "snapshot_path",
]
