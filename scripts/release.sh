#!/usr/bin/env bash
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
#
# Cut a Local Whisper release end-to-end.
#
# Usage: ./scripts/release.sh X.Y.Z
#
# Flow:
#   1. Sanity checks (clean tree, on main, ahead of origin/main or level with it)
#   2. Bumps the version in pyproject.toml, uv.lock, and the mobile app
#   3. Rewrites CHANGELOG.md [Unreleased] → [X.Y.Z] - TODAY
#   4. Runs every check here, as strictly as a clean machine would: tests with an
#      empty home and no network, on both Python versions and as an older macOS,
#      then Swift, Flutter, and the documentation
#   5. Builds and signs Local Whisper.app and zips it
#   6. Shows the diff and waits for confirmation
#   7. Commits, pushes main once, and tags
#   8. Creates the GitHub release with the app, wheel, and source archive
#   9. Updates the homebrew-local-whisper formula in one commit
#
# GitHub runs no checks on a push. Step 4 is the only gate, and it stops everything.
#
# Requirements:
#   - `gh` authed to github.com with push on both repos
#   - homebrew-local-whisper checked out at ../homebrew-local-whisper
#     (override with HOMEBREW_TAP_DIR=/path/to/tap)
#   - .venv with the dev dependencies, uv, swift, flutter, and mint
#   - LOCAL_WHISPER_SIGN_IDENTITY: the certificate every release is signed with.
#     macOS ties the permissions people granted to it, so it must not change.

set -euo pipefail

if [ $# -ne 1 ]; then
  echo "usage: $0 X.Y.Z" >&2
  exit 2
fi

VERSION="$1"
TAG="v${VERSION}"
TODAY="$(date +%Y-%m-%d)"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAP_DIR="${HOMEBREW_TAP_DIR:-${REPO_ROOT}/../homebrew-local-whisper}"

cd "$REPO_ROOT"

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: version must be X.Y.Z (got '$VERSION')" >&2
  exit 2
fi

echo "==> Releasing $TAG ($TODAY)"

# 1. Sanity checks
if [ -n "$(git status --porcelain)" ]; then
  echo "error: working tree not clean" >&2
  git status --short
  exit 1
fi

branch="$(git branch --show-current)"
if [ "$branch" != "main" ]; then
  echo "error: must be on main (currently on '$branch')" >&2
  exit 1
fi

git fetch origin --quiet
if ! git merge-base --is-ancestor origin/main HEAD; then
  echo "error: origin/main has commits that are not here" >&2
  exit 1
fi

SIGN_IDENTITY="${LOCAL_WHISPER_SIGN_IDENTITY:-}"
identities="$(security find-identity -p codesigning)"
if [ -z "$SIGN_IDENTITY" ] || [[ "$identities" != *"\"$SIGN_IDENTITY\""* ]]; then
  echo "error: set LOCAL_WHISPER_SIGN_IDENTITY to the certificate releases are signed with" >&2
  exit 1
fi

if git rev-parse "$TAG" >/dev/null 2>&1; then
  echo "error: tag $TAG already exists locally" >&2
  exit 1
fi

if git ls-remote --tags origin "refs/tags/$TAG" | grep -q .; then
  echo "error: tag $TAG already exists on origin" >&2
  exit 1
fi

if [ ! -d "$TAP_DIR/.git" ]; then
  echo "error: homebrew tap not found at $TAP_DIR" >&2
  echo "       set HOMEBREW_TAP_DIR or clone gabrimatic/homebrew-local-whisper there" >&2
  exit 1
fi

if [ ! -x ".venv/bin/python" ]; then
  echo "error: .venv/bin/python is required to run release tests" >&2
  exit 1
fi

# 2. Bump version strings
python3 - "$VERSION" <<'PY'
import re, sys, pathlib, plistlib
version = sys.argv[1]

pyproject = pathlib.Path("pyproject.toml")
text = pyproject.read_text()
text, n = re.subn(r'^version\s*=\s*"[^"]+"', f'version = "{version}"', text, count=1, flags=re.M)
if n != 1:
    raise SystemExit("failed to rewrite pyproject.toml version")
pyproject.write_text(text)

mobile = pathlib.Path("src/flutter/local_whisper")
pubspec = mobile / "pubspec.yaml"
text = pubspec.read_text()
match = re.search(r'^version:[ \t]*\d+\.\d+\.\d+\+(\d+)[ \t]*$', text, re.M)
if not match:
    raise SystemExit("failed to find mobile version and build number")
build_number = int(match.group(1)) + 1
text = text[:match.start()] + f"version: {version}+{build_number}" + text[match.end():]
pubspec.write_text(text)

keyboard = mobile / "ios/LocalWhisperKeyboard/Info.plist"
info = plistlib.loads(keyboard.read_bytes())
info["CFBundleShortVersionString"] = version
info["CFBundleVersion"] = str(build_number)
keyboard.write_bytes(plistlib.dumps(info, sort_keys=False))
PY

# uv.lock records the project version; keep it in step so `uv sync --locked` passes in CI.
uv lock --quiet
# The editable install in .venv keeps the version it was installed with. Refresh
# it, or this checkout's `wh version` and About panel stay on the old release.
# --inexact leaves extras such as apple-fm-sdk in place.
uv sync --locked --inexact --quiet

# 3. Rewrite CHANGELOG [Unreleased] → [X.Y.Z] - TODAY
python3 - "$VERSION" "$TODAY" <<'PY'
import re, sys, pathlib
version, today = sys.argv[1], sys.argv[2]
path = pathlib.Path("CHANGELOG.md")
text = path.read_text()
if f"## [{version}]" in text:
    print(f"note: CHANGELOG already has a [{version}] section; leaving it alone")
else:
    text, n = re.subn(r"^## \[Unreleased\].*$", f"## [{version}] - {today}", text, count=1, flags=re.M)
    if n != 1:
        raise SystemExit("failed to find [Unreleased] heading in CHANGELOG.md")
    path.write_text(text)
PY

# 4. Every check, on this Mac
echo "==> Checking everything here first"
WORK="$(mktemp -d -t lw-release)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/home"
# A test that needs this Mac's models or the internet passes here and fails on
# a clean machine. Give it neither.
cat > "$WORK/offline.sb" <<'SB'
(version 1)
(allow default)
(deny network-outbound (remote ip "*:*"))
(allow network-outbound (remote ip "localhost:*"))
SB
offline() { HOME="$WORK/home" sandbox-exec -f "$WORK/offline.sb" "$@"; }

bash -n setup.sh && bash -n install.sh
.venv/bin/ruff check src/ tests/
offline .venv/bin/python -c "
from whisper_voice.app import App
from whisper_voice.audio import Recorder
from whisper_voice.audio_processor import AudioProcessor
from whisper_voice.backup import Backup
from whisper_voice.config import get_config
from whisper_voice.grammar import Grammar
from whisper_voice.ipc_server import IPCServer
from whisper_voice.transcriber import Transcriber
"
offline .venv/bin/python -m pytest tests/ -q --ignore=tests/test_flow.py
UV_PROJECT_ENVIRONMENT="$WORK/py311" uv sync --locked --quiet --python 3.11
# Before macOS 26 parts of the app are off. The tests have to hold there too.
cat > "$WORK/as_older_macos.py" <<'PY'
import platform
import sys

platform.mac_ver = lambda *_: ("15.7", ("", "", ""), "arm64")

import pytest

sys.exit(pytest.main(["tests/", "-q", "--ignore=tests/test_flow.py"]))
PY
offline "$WORK/py311/bin/python" "$WORK/as_older_macos.py"
(cd LocalWhisperUI && swift build -c release && swift test)
(cd src/flutter/local_whisper && flutter pub get --enforce-lockfile && flutter analyze && flutter test)
(cd doc && mint validate && mint broken-links)

# 5. The app
echo "==> Building and signing the app"
LOCAL_WHISPER_SIGN_IDENTITY="$SIGN_IDENTITY" .venv/bin/lw build
APP="LocalWhisperUI/.build/Local Whisper.app"
codesign --verify --strict --deep "$APP"
# Read whole, not through grep -q: that stops reading at the first match, and
# with pipefail the cut-off codesign counts as a failure.
signature="$(codesign -d -r- "$APP" 2>&1; codesign -dv "$APP" 2>&1)"
if [[ "$signature" != *"certificate leaf"* ]]; then
  echo "error: the app is not signed with a certificate; permissions would be lost with every update" >&2
  exit 1
fi
if [[ "$signature" != *"(runtime)"* ]]; then
  echo "error: the app is signed without the hardened runtime" >&2
  exit 1
fi
mkdir "$WORK/dist"
APP_ZIP="$WORK/dist/LocalWhisper-${VERSION}-arm64.zip"
# Inside a folder of its own: Homebrew steps into a lone top folder, and that
# must not be the app itself.
mkdir "$WORK/LocalWhisper-${VERSION}"
ditto "$APP" "$WORK/LocalWhisper-${VERSION}/Local Whisper.app"
ditto -c -k --norsrc --noextattr --keepParent "$WORK/LocalWhisper-${VERSION}" "$APP_ZIP"
uv build --quiet --out-dir "$WORK/dist"

# 6. Confirm
echo
echo "==> Pending changes:"
git --no-pager diff --stat
echo
read -r -p "Proceed with commit + tag + push? [y/N] " reply
if [[ ! "$reply" =~ ^[Yy]$ ]]; then
  echo "aborted"
  exit 1
fi

# 7. Commit, push, and publish the tag
git add pyproject.toml uv.lock CHANGELOG.md \
  src/flutter/local_whisper/pubspec.yaml src/flutter/local_whisper/ios/LocalWhisperKeyboard/Info.plist
git commit -m "chore: release $TAG"
git push origin main
git tag -a "$TAG" -m "$TAG"
git push origin "$TAG"

# 8. GitHub release
notes_file="$(mktemp -t lw-release-notes-XXXX).md"
python3 - "$VERSION" "$notes_file" <<'PY'
import re, sys, pathlib
version, out = sys.argv[1], sys.argv[2]
text = pathlib.Path("CHANGELOG.md").read_text()
m = re.search(rf"## \[{re.escape(version)}\][^\n]*\n(.*?)(?=\n## \[|\Z)", text, re.DOTALL)
if not m:
    raise SystemExit(f"no CHANGELOG section found for {version}")
pathlib.Path(out).write_text(m.group(1).strip() + "\n")
PY
gh release create "$TAG" --title "$TAG" --notes-file "$notes_file" "$WORK"/dist/*.zip "$WORK"/dist/*.whl "$WORK"/dist/*.tar.gz
rm -f "$notes_file"

# 9. Homebrew formula: the source, the app, and the Python packages together
echo "==> Bumping homebrew formula in $TAP_DIR"
tarball_url="https://github.com/gabrimatic/local-whisper/archive/refs/tags/${TAG}.tar.gz"
tmp_tarball="$(mktemp -t lw-tarball-XXXX).tar.gz"
for attempt in 1 2 3 4 5; do
  if curl -fsSL "$tarball_url" -o "$tmp_tarball"; then
    break
  fi
  sleep 3
done
new_sha="$(shasum -a 256 "$tmp_tarball" | awk '{print $1}')"
rm -f "$tmp_tarball"
app_url="https://github.com/gabrimatic/local-whisper/releases/download/${TAG}/$(basename "$APP_ZIP")"
app_sha="$(shasum -a 256 "$APP_ZIP" | awk '{print $1}')"

(
  cd "$TAP_DIR"
  git fetch origin --quiet
  git checkout main
  git pull --ff-only
  python3 - "$tarball_url" "$new_sha" "$app_url" "$app_sha" <<'PY'
import pathlib, re, sys
new_url, new_sha, app_url, app_sha = sys.argv[1:]
path = pathlib.Path("Formula/local-whisper.rb")
text = path.read_text()
text, n1 = re.subn(
    r'url "https://github\.com/gabrimatic/local-whisper/archive/refs/tags/v[^"]+"',
    f'url "{new_url}"',
    text, count=1,
)
text, n2 = re.subn(
    r'(url "https://github\.com/gabrimatic/local-whisper/archive/refs/tags/[^"]+"\n\s*sha256 ")[^"]+(")',
    rf'\g<1>{new_sha}\g<2>',
    text, count=1,
)
text, n3 = re.subn(
    r'(resource "native-ui" do\n\s*url ")[^"]+("\n\s*sha256 ")[^"]+(")',
    rf'\g<1>{app_url}\g<2>{app_sha}\g<3>',
    text, count=1,
)
if (n1, n2, n3) != (1, 1, 1):
    raise SystemExit(f"unexpected substitution counts: url={n1}, sha={n2}, app={n3}")
text = re.sub(r"\n  revision \d+\n", "\n", text)
path.write_text(text)
PY
  uv run scripts/formula_resources.py --write
  brew style Formula/local-whisper.rb
  if git diff --quiet; then
    echo "formula already up to date"
  else
    git add Formula/local-whisper.rb
    git commit -m "local-whisper $VERSION"
    git push
  fi
)

echo
echo "==> Done."
echo "    Release: https://github.com/gabrimatic/local-whisper/releases/tag/$TAG"
echo "    Formula: https://github.com/gabrimatic/homebrew-local-whisper/blob/main/Formula/local-whisper.rb"
