# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""Release gates must stop before publishing an unverified tag."""

import os
import shutil
import subprocess
from pathlib import Path


def _release_checkout(tmp_path, *, with_tests):
    root = tmp_path / "app"
    scripts = root / "scripts"
    scripts.mkdir(parents=True)
    shutil.copy2(Path(__file__).resolve().parents[1] / "scripts/release.sh", scripts / "release.sh")
    (root / "pyproject.toml").write_text('version = "1.10.1"\n')
    (root / "CHANGELOG.md").write_text("## [Unreleased]\n\n- Fixed recording.\n")
    (root / "setup.sh").write_text("true\n")
    (root / "install.sh").write_text("true\n")
    (root / "LocalWhisperUI").mkdir()
    mobile = root / "src/flutter/local_whisper"
    keyboard = mobile / "ios/LocalWhisperKeyboard/Info.plist"
    keyboard.parent.mkdir(parents=True)
    keyboard.write_text(
        "<plist><dict><key>CFBundleShortVersionString</key><string>1.0.0</string><key>CFBundleVersion</key><string>1</string></dict></plist>"
    )
    (mobile / "pubspec.yaml").write_text("version: 1.0.0+1\n")
    tap = tmp_path / "tap"
    (tap / ".git").mkdir(parents=True)
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    trace = tmp_path / "commands.txt"
    git = bin_dir / "git"
    git.write_text("""#!/bin/sh
printf '%s\n' "git $*" >> "$RELEASE_TEST_TRACE"
case "$1 $2" in
  'branch --show-current') echo main ;;
  'rev-parse HEAD'|'rev-parse origin/main') echo abc123 ;;
  rev-parse*) exit 1 ;;
esac
""")
    git.chmod(0o755)
    gh = bin_dir / "gh"
    gh.write_text("""#!/bin/sh
printf '%s\n' "gh $*" >> "$RELEASE_TEST_TRACE"
case "$1 $2" in
  'run list') echo 42 ;;
  *) exit 1 ;;
esac
""")
    gh.chmod(0o755)
    uv = bin_dir / "uv"
    uv.write_text("""#!/bin/sh
printf '%s\n' "uv $*" >> "$RELEASE_TEST_TRACE"
""")
    uv.chmod(0o755)
    for name, answer in {
        "sandbox-exec": "",
        "swift": "",
        "flutter": "",
        "ditto": "",
        "brew": "",
        "security": """echo '  1) ABC "Test Signing"'""",
        "codesign": "echo 'designated => certificate leaf = H\"abc\" flags=0x10000(runtime)'",
    }.items():
        tool = bin_dir / name
        tool.write_text(f"""#!/bin/sh
printf '%s\\n' "{name} $*" >> "$RELEASE_TEST_TRACE"
{answer}
""")
        tool.chmod(0o755)
    if with_tests:
        venv = root / ".venv/bin"
        venv.mkdir(parents=True)
        for name in ("python", "ruff", "lw"):
            (venv / name).write_text("#!/bin/sh\nexit 0\n")
            (venv / name).chmod(0o755)
    env = {
        **os.environ,
        "PATH": f"{bin_dir}:{os.environ['PATH']}",
        "HOMEBREW_TAP_DIR": str(tap),
        "RELEASE_TEST_TRACE": str(trace),
        "LOCAL_WHISPER_SIGN_IDENTITY": "Test Signing",
    }
    return root, env, trace


def test_missing_test_environment_stops_before_version_mutation(tmp_path):
    root, env, _ = _release_checkout(tmp_path, with_tests=False)

    result = subprocess.run(
        ["bash", "scripts/release.sh", "1.11.0"],
        cwd=root,
        env=env,
        input="n\n",
        text=True,
        capture_output=True,
        timeout=10,
    )

    assert result.returncode != 0
    assert (root / "pyproject.toml").read_text() == 'version = "1.10.1"\n'


def test_failed_local_check_pushes_and_publishes_nothing(tmp_path):
    root, env, trace = _release_checkout(tmp_path, with_tests=True)
    swift = tmp_path / "bin/swift"
    swift.write_text('#!/bin/sh\nprintf "%s\\n" "swift $*" >> "$RELEASE_TEST_TRACE"\nexit 1\n')

    result = subprocess.run(
        ["bash", "scripts/release.sh", "1.11.0"],
        cwd=root,
        env=env,
        input="y\n",
        text=True,
        capture_output=True,
        timeout=10,
    )

    assert result.returncode != 0
    commands = trace.read_text().splitlines()
    assert "swift build -c release" in commands
    assert not any(command.startswith(("git commit", "git push", "git tag -a", "gh release")) for command in commands)
