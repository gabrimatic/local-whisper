#!/bin/bash
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
#
# Local Whisper setup
# Installs the local macOS dictation service and its selected model
#

set -e

# Colors
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m' # No Color

# Get script directory
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MODEL_PREP_TIMEOUT_SECONDS=180

log_step() { echo -e "\n${CYAN}▶${NC} $1"; }
log_ok()   { echo -e "  ${GREEN}✓${NC} $1"; }
log_warn() { echo -e "  ${YELLOW}⚠${NC} $1"; }
log_info() { echo -e "  ${DIM}›${NC} $1"; }

fail() {
    echo ""
    echo -e "  ${RED}✗${NC} $1"
    echo -e "\n${RED}Setup failed.${NC} Fix the issue above and run this script again.\n"
    exit 1
}

run_with_timeout() {
    local seconds="$1"
    shift

    "$@" &
    local pid=$!

    (
        sleep "$seconds"
        if kill -0 "$pid" 2>/dev/null; then
            kill -TERM "$pid" 2>/dev/null || true
            sleep 5
            kill -KILL "$pid" 2>/dev/null || true
        fi
    ) &
    local watchdog=$!

    local status=0
    wait "$pid" || status=$?
    kill "$watchdog" 2>/dev/null || true
    wait "$watchdog" 2>/dev/null || true

    if [[ "$status" -eq 137 || "$status" -eq 143 ]]; then
        return 124
    fi
    return "$status"
}

write_plist() {
    # KeepAlive={SuccessfulExit=false} restarts on crash but honors `wh stop`.
    cat > "$PLIST_PATH" <<PLIST_EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>com.local-whisper</string>
    <key>ProgramArguments</key>
    <array>
        <string>$RUNTIME_BIN</string>
        <string>$VENV_DIR/bin/wh</string>
        <string>_run</string>
    </array>
    <key>EnvironmentVariables</key>
    <dict>
        <key>PATH</key>
        <string>/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin</string>
        <key>HF_HUB_CACHE</key>
        <string>$HOME/.whisper/models</string>
        <key>HF_HUB_DISABLE_TELEMETRY</key>
        <string>1</string>
    </dict>
    <key>RunAtLoad</key>
    <${1}/>
    <key>KeepAlive</key>
    <dict>
        <key>SuccessfulExit</key>
        <false/>
    </dict>
    <key>ThrottleInterval</key>
    <integer>10</integer>
    <key>ExitTimeOut</key>
    <integer>30</integer>
    <key>ProcessType</key>
    <string>Interactive</string>
    <key>StandardOutPath</key>
    <string>$LOG_PATH</string>
    <key>StandardErrorPath</key>
    <string>$HOME/.whisper/service.err.log</string>
</dict>
</plist>
PLIST_EOF
}

check_ax() {
    "$RUNTIME_BIN" -c "
from whisper_voice.utils import check_accessibility_trusted
print('yes' if check_accessibility_trusted() else 'no')
" 2>/dev/null
}

check_mic() {
    "$RUNTIME_BIN" -c "
from whisper_voice.utils import check_microphone_permission
ok, _ = check_microphone_permission()
print('yes' if ok else 'no')
" 2>/dev/null
}

# ============================================================================
# Header
# ============================================================================

echo ""
echo -e "${BOLD}╭────────────────────────────────────────╮${NC}"
echo -e "${BOLD}│${NC}  ${CYAN}Local Whisper${NC} · Setup                 ${BOLD}│${NC}"
echo -e "${BOLD}│${NC}  ${DIM}Local dictation · Grammar · TTS${NC}        ${BOLD}│${NC}"
echo -e "${BOLD}╰────────────────────────────────────────╯${NC}"
echo ""
echo -e "  ${BOLD}What this does:${NC}"
echo -e "  ${DIM}1. Installs the local app dependencies.${NC}"
echo -e "  ${DIM}2. Downloads and warms the default speech model once.${NC}"
echo -e "  ${DIM}3. Adds the menu bar service and asks for macOS permissions.${NC}"
echo ""
echo -e "  ${DIM}Speech is processed on this Mac. Nothing is uploaded unless you set up a remote server yourself.${NC}"

# ============================================================================
# System requirements
# ============================================================================

log_step "Checking this Mac..."

if [[ "$OSTYPE" != "darwin"* ]]; then
    fail "macOS required. Detected: $OSTYPE"
fi

ARCH=$(uname -m)
if [[ "$ARCH" != "arm64" ]]; then
    fail "Apple Silicon required. Detected: $ARCH"
fi

MACOS_VERSION=$(sw_vers -productVersion)
MACOS_MAJOR=$(echo "$MACOS_VERSION" | cut -d'.' -f1)
log_ok "macOS $MACOS_VERSION"
if [[ "$MACOS_MAJOR" -lt 26 ]]; then
    log_info "Apple Intelligence grammar requires macOS 26+; use Ollama or LM Studio on this Mac."
fi

# ============================================================================
# Homebrew
# ============================================================================

log_step "Checking Homebrew..."

if ! command -v brew &> /dev/null; then
    log_info "Installing Homebrew..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" || \
        fail "Homebrew install failed. Visit https://brew.sh"
    eval "$(/opt/homebrew/bin/brew shellenv)"
fi
log_ok "Homebrew ready"

# ============================================================================
# Python
# ============================================================================

log_step "Checking Python..."

# Find a compatible Python (3.11 or 3.12). Misaki (Kokoro TTS dep) requires <3.13.
PYTHON_BIN=""
for candidate in python3.12 python3.11 python3; do
    if command -v "$candidate" &> /dev/null; then
        _VER=$("$candidate" --version 2>&1 | cut -d' ' -f2)
        _MAJ=$(echo "$_VER" | cut -d'.' -f1)
        _MIN=$(echo "$_VER" | cut -d'.' -f2)
        if [[ "$_MAJ" -eq 3 && "$_MIN" -ge 11 && "$_MIN" -lt 13 ]]; then
            PYTHON_BIN=$(command -v "$candidate")
            PYTHON_VERSION="$_VER"
            break
        fi
    fi
done

if [[ -z "$PYTHON_BIN" ]]; then
    log_info "No compatible Python found. Installing python@3.12 via Homebrew..."
    brew install python@3.12 || fail "Failed to install Python 3.12"
    PYTHON_BIN="$(brew --prefix python@3.12)/bin/python3.12"
    PYTHON_VERSION=$("$PYTHON_BIN" --version 2>&1 | cut -d' ' -f2)
fi
log_ok "Python $PYTHON_VERSION ($PYTHON_BIN)"

# ============================================================================
# Virtual environment + package install
# ============================================================================

log_step "Installing Local Whisper..."

VENV_DIR="$SCRIPT_DIR/.venv"
# Stable service runtime: a private copy of the Python interpreter. macOS TCC
# identifies unsigned binaries by code hash, and the venv's python3.x is a
# symlink into Homebrew — every `brew upgrade` of Python replaces the target,
# so the service shows up as a brand-new "python3.x" in Privacy & Security and
# permissions must be granted again. A copy freezes the identity.
RUNTIME_BIN="$VENV_DIR/bin/local-whisper"

# Recreate venv if it exists but uses an incompatible Python
if [[ -d "$VENV_DIR" ]]; then
    VENV_PY_VER=$("$VENV_DIR/bin/python3" --version 2>&1 | cut -d' ' -f2 || echo "0.0.0")
    VENV_PY_MIN=$(echo "$VENV_PY_VER" | cut -d'.' -f2)
    if [[ "$VENV_PY_MIN" -lt 11 || "$VENV_PY_MIN" -ge 13 ]]; then
        log_info "Recreating venv (was Python $VENV_PY_VER, need 3.11-3.12)..."
        rm -rf "$VENV_DIR"
    fi
fi

if [[ ! -d "$VENV_DIR" ]]; then
    "$PYTHON_BIN" -m venv "$VENV_DIR" || fail "Failed to create virtual environment"
fi

source "$VENV_DIR/bin/activate" || fail "Failed to activate virtual environment"

# Install the exact dependency versions this release was tested with
# (uv.lock), not whatever is newest today. A model runtime that changed
# under the app is the hardest kind of breakage to diagnose.
if ! command -v uv &> /dev/null; then
    log_info "Installing uv (reads the dependency lock)..."
    brew install uv -q || log_warn "uv install failed. Falling back to pip without the lock."
fi

# Apple Intelligence Foundation Models SDK support is public on macOS 26+.
# Earlier systems skip the optional extra and fall back to Ollama or LM Studio.
EXTRA_ARGS=()
PIP_TARGET="$SCRIPT_DIR"
if [[ "$MACOS_MAJOR" -ge 26 ]]; then
    EXTRA_ARGS=(--extra apple-intelligence)
    PIP_TARGET="$SCRIPT_DIR[apple-intelligence]"
fi

INSTALLED_WITH_LOCK=false
if command -v uv &> /dev/null && [[ -f "$SCRIPT_DIR/uv.lock" ]]; then
    if (cd "$SCRIPT_DIR" && UV_PROJECT_ENVIRONMENT="$VENV_DIR" uv sync --locked --no-dev "${EXTRA_ARGS[@]}" --python "$VENV_DIR/bin/python3" -q); then
        INSTALLED_WITH_LOCK=true
    else
        log_warn "Locked install failed. Falling back to pip without the lock."
    fi
fi
if [[ "$INSTALLED_WITH_LOCK" != true ]]; then
    "$VENV_DIR/bin/python3" -m ensurepip -q 2>/dev/null || true
    "$VENV_DIR/bin/python3" -m pip install --upgrade pip -q || fail "Failed to upgrade pip"
    "$VENV_DIR/bin/python3" -m pip install -e "$PIP_TARGET" -q || fail "Failed to install package"
fi
[[ -x "$VENV_DIR/bin/wh" ]] || fail "Install finished, but the wh command is missing"
if [[ "$MACOS_MAJOR" -ge 26 ]]; then
    log_ok "Package installed (with Apple Intelligence)"
else
    log_ok "Package installed"
fi

# ============================================================================
# Stable service runtime
# ============================================================================
# Copy the resolved interpreter to $RUNTIME_BIN so the service's TCC identity
# survives Homebrew Python upgrades. The copy still resolves the venv through
# the adjacent pyvenv.cfg, exactly like the symlink it replaces. Refresh only
# when the copy is missing or can no longer run (its Python was removed) —
# refreshing changes the code hash and requires re-granting permissions once.
if [[ -x "$RUNTIME_BIN" ]] && ! "$RUNTIME_BIN" --version &> /dev/null; then
    log_info "Service runtime no longer works (Python upgraded/removed) — refreshing"
    rm -f "$RUNTIME_BIN"
fi
if [[ ! -f "$RUNTIME_BIN" ]]; then
    REAL_PY=$(readlink -f "$VENV_DIR/bin/python3")
    cp "$REAL_PY" "$RUNTIME_BIN" || fail "Failed to create stable service runtime"
    chmod 755 "$RUNTIME_BIN"
    "$RUNTIME_BIN" --version &> /dev/null || fail "Stable service runtime failed to run"
    log_ok "Stable service runtime created (permissions will show as \"local-whisper\")"
else
    log_ok "Stable service runtime present"
fi

# ============================================================================
# Configuration
# ============================================================================

log_step "Configuring..."
mkdir -p "$HOME/.whisper"

"$VENV_DIR/bin/python" -c "
import re
from whisper_voice.config import DEFAULT_CONFIG
from pathlib import Path

config_path = Path.home() / '.whisper' / 'config.toml'

if not config_path.exists():
    config_path.write_text(DEFAULT_CONFIG, encoding='utf-8')
    print('created')
else:
    existing = config_path.read_text(encoding='utf-8')
    existing_sections = set(re.findall(r'^\[([^\]]+)\]', existing, re.MULTILINE))
    default_blocks = re.split(r'(?=^\[[^\]]+\])', DEFAULT_CONFIG, flags=re.MULTILINE)
    appended = []
    for block in default_blocks:
        m = re.match(r'^\[([^\]]+)\]', block)
        if m and m.group(1) not in existing_sections:
            appended.append(block.rstrip())
    if appended:
        with config_path.open('a', encoding='utf-8') as f:
            f.write('\n')
            f.write('\n'.join(appended))
            f.write('\n')
        print('updated')
    else:
        print('current')
" 2>/dev/null && log_ok "Config at ~/.whisper/config.toml" || log_warn "Could not write config"

mkdir -p "$HOME/.whisper/models"

# ============================================================================
# Models
# ============================================================================

log_step "Getting the speech model ready..."

# ffmpeg is a hard requirement for Parakeet-TDT (the default engine): its
# audio loader shells out to `ffmpeg` for every transcribe call. Install
# before anything is loaded so a fresh machine can transcribe immediately.
if ! command -v ffmpeg &>/dev/null; then
    brew install ffmpeg -q 2>/dev/null || log_warn "ffmpeg install failed (transcription will not work)"
fi

# One code path for every engine and model: the same downloader the app
# uses, with progress, no time limit, and a download that continues where it
# stopped if this is interrupted. Only the selected engine's model is
# fetched; others download from Settings when you switch to them.
if HF_HUB_DISABLE_TELEMETRY=1 "$VENV_DIR/bin/wh" _prepare_models; then
    log_ok "Model ready"
else
    log_warn "The model is not ready yet. It downloads when the service starts, or run: wh doctor --fix"
fi

# Text-to-speech needs espeak-ng (tiny) and, when it is on, a spaCy model.
# The Kokoro voice itself is downloaded by the step above when TTS is on.
TTS_ENABLED=$("$VENV_DIR/bin/python3" -c "
from whisper_voice.config import load_config
print('true' if load_config().tts.enabled else 'false')
" 2>/dev/null || echo "false")

if ! brew list espeak-ng &>/dev/null 2>&1; then
    brew install espeak-ng -q 2>/dev/null || log_warn "espeak-ng install failed (text-to-speech may not work)"
fi

if [ "$TTS_ENABLED" = "true" ]; then
    # Skip the spaCy download when the model is already available.
    if ! "$VENV_DIR/bin/python3" -c "import en_core_web_sm" 2>/dev/null; then
        if run_with_timeout "$MODEL_PREP_TIMEOUT_SECONDS" "$VENV_DIR/bin/python3" -m spacy download en_core_web_sm -q 2>/dev/null; then
            true
        elif [[ "$?" -eq 124 ]]; then
            log_warn "spacy model download timed out (text-to-speech may not work)"
        else
            log_warn "spacy model download failed (text-to-speech may not work)"
        fi
    fi
else
    log_info "Text-to-speech is off. Turn it on in Settings -> Voice to download the Kokoro voice (~360 MB)."
fi

# ============================================================================
# Build Swift UI
# ============================================================================

log_step "Building the menu bar app..."

SWIFT_UI_DIR="$SCRIPT_DIR/LocalWhisperUI"
SWIFT_UI_DEST="$HOME/.whisper/LocalWhisperUI.app"

if [[ -d "$SWIFT_UI_DIR" ]]; then
    if ! command -v swift &> /dev/null; then
        log_warn "Swift not found. Service will run headless (rebuild later: wh build)"
    else
        cd "$SWIFT_UI_DIR"

        SWIFT_BUILD_LOG=$(mktemp)
        if swift build -c release >"$SWIFT_BUILD_LOG" 2>&1; then
            # Surface compiler warnings even on success so they don't silently pile up.
            if grep -iq "warning:" "$SWIFT_BUILD_LOG"; then
                log_warn "Swift build produced warnings:"
                grep -i "warning:" "$SWIFT_BUILD_LOG" >&2 || true
            fi
            rm -f "$SWIFT_BUILD_LOG"
            SWIFT_BIN="$SWIFT_UI_DIR/.build/release/LocalWhisperUI"
            SWIFT_SPEECH_BIN="$SWIFT_UI_DIR/.build/release/LocalWhisperSpeech"
            if [[ -f "$SWIFT_BIN" && -f "$SWIFT_SPEECH_BIN" ]]; then
                rm -rf "$SWIFT_UI_DEST"
                APP_MACOS="$SWIFT_UI_DEST/Contents/MacOS"
                APP_RES="$SWIFT_UI_DEST/Contents/Resources"
                mkdir -p "$APP_MACOS" "$APP_RES"
                cp "$SWIFT_BIN" "$APP_MACOS/LocalWhisperUI"
                cp "$SWIFT_SPEECH_BIN" "$APP_MACOS/LocalWhisperSpeech"

                cat > "$SWIFT_UI_DEST/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>LocalWhisperUI</string>
    <key>CFBundleIdentifier</key>
    <string>com.local-whisper.ui</string>
    <key>CFBundleName</key>
    <string>Local Whisper</string>
    <key>CFBundleVersion</key>
    <string>1.15.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.15.0</string>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSpeechRecognitionUsageDescription</key>
    <string>Local Whisper uses Apple's on-device SpeechTranscriber when you select the Apple speech model.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Local Whisper checks grammar and transcription servers you set up on your own network.</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
</dict>
</plist>
PLIST

                cp "$SCRIPT_DIR/src/whisper_voice/assets/LocalWhisper.icns" "$SWIFT_UI_DEST/Contents/Resources/AppIcon.icns"
                cp -R "$SWIFT_UI_DIR/Resources/" "$APP_RES/"
                log_ok "LocalWhisperUI built"
            else
                log_warn "Build produced no binary. Service will run headless."
            fi
        else
            log_warn "Swift build failed (requires macOS 26+ SDK). Service will run headless."
            log_info "Build log: $SWIFT_BUILD_LOG"
        fi

        cd "$SCRIPT_DIR"
    fi
else
    log_warn "LocalWhisperUI source not found. Service will run headless."
fi

# ============================================================================
# LaunchAgent
# ============================================================================

log_step "Adding the background service..."

# Legacy cleanup
osascript -e 'tell application "System Events" to delete (login items whose name is "Local Whisper")' 2>/dev/null || true
if command -v brew &> /dev/null; then
    brew services stop local-whisper 2>/dev/null || true
fi
if [[ -f "$HOME/Library/LaunchAgents/homebrew.mxcl.local-whisper.plist" ]]; then
    launchctl unload "$HOME/Library/LaunchAgents/homebrew.mxcl.local-whisper.plist" 2>/dev/null || true
    rm -f "$HOME/Library/LaunchAgents/homebrew.mxcl.local-whisper.plist"
fi
if [[ -f "$HOME/Library/LaunchAgents/info.gabrimatic.local-whisper.plist" ]]; then
    launchctl unload "$HOME/Library/LaunchAgents/info.gabrimatic.local-whisper.plist" 2>/dev/null || true
    rm -f "$HOME/Library/LaunchAgents/info.gabrimatic.local-whisper.plist"
fi

# Stop any running instance
if [[ -f "$HOME/Library/LaunchAgents/com.local-whisper.plist" ]]; then
    launchctl unload "$HOME/Library/LaunchAgents/com.local-whisper.plist" 2>/dev/null || true
fi
pkill -f "wh _run" 2>/dev/null || true
pkill -f "whisper_voice" 2>/dev/null || true
pkill -x "Local Whisper" 2>/dev/null || true
pkill -x "LocalWhisperUI" 2>/dev/null || true
sleep 1

# Clean stale runtime files
rm -f "$HOME/.whisper/service.lock" "$HOME/.whisper/ipc.sock" "$HOME/.whisper/cmd.sock"

WH_BIN="$VENV_DIR/bin/wh"
if [[ ! -f "$WH_BIN" ]]; then
    fail "wh binary not found at $WH_BIN"
fi

PLIST_PATH="$HOME/Library/LaunchAgents/com.local-whisper.plist"
LOG_PATH="$HOME/.whisper/service.log"
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/.whisper"

log_ok "Service prepared"

# ============================================================================
# Permissions
# ============================================================================
# Both permissions are requested from the stable runtime binary (the same one
# the LaunchAgent runs). macOS TCC grants apply per code identity, so granting
# here means the service inherits the same access — and because the runtime is
# a frozen copy, the grant survives Homebrew Python upgrades.
#
# The permission dialogs will show "local-whisper" as the app name.

log_step "Checking macOS permissions..."
log_info "macOS shows \"local-whisper\" in permission dialogs. That is the background service."
log_info "Older \"python3.x\" rows in Privacy & Security are stale — you can remove them."

# Request Accessibility (opens System Settings if not granted)
AX_OK=$("$VENV_DIR/bin/python3" -c "
from whisper_voice.utils import check_accessibility_trusted, request_accessibility_permission
if check_accessibility_trusted():
    print('yes')
else:
    request_accessibility_permission()
    print('no')
" 2>/dev/null) || AX_OK="no"

if [ "$AX_OK" = "yes" ]; then
    log_ok "Accessibility"
fi

# Request Microphone (shows system dialog if not determined, may block up to 30s)
log_info "If a microphone dialog appears, click Allow."
MIC_OK=$(check_mic) || MIC_OK="no"

if [ "$MIC_OK" = "yes" ]; then
    log_ok "Microphone"
fi

# If either is missing, enter verification loop
if [ "$AX_OK" != "yes" ] || [ "$MIC_OK" != "yes" ]; then
    echo ""
    [ "$AX_OK" != "yes" ] && log_warn "Accessibility: not yet granted"
    [ "$MIC_OK" != "yes" ] && log_warn "Microphone: not yet granted"
    echo ""
    log_info "Grant the permissions above in System Settings, then press Enter."
    log_info "Look for \"local-whisper\" in the permission lists; that is Local Whisper's runtime."
    [ "$AX_OK" != "yes" ] && log_info "  → Privacy & Security → Accessibility"
    [ "$MIC_OK" != "yes" ] && log_info "  → Privacy & Security → Microphone"

    ATTEMPT=0
    while [ $ATTEMPT -lt 3 ]; do
        echo ""
        read -r -p "  Press Enter to verify... "

        AX_OK=$(check_ax) || AX_OK="no"
        MIC_OK=$(check_mic) || MIC_OK="no"

        if [ "$AX_OK" = "yes" ] && [ "$MIC_OK" = "yes" ]; then
            break
        fi

        ATTEMPT=$((ATTEMPT + 1))

        [ "$AX_OK" != "yes" ] && log_warn "Accessibility: still not granted"
        [ "$MIC_OK" != "yes" ] && log_warn "Microphone: still not granted"

        if [ $ATTEMPT -ge 3 ]; then
            echo ""
            log_warn "Continuing without full permissions. The service may not work."
            log_info "Grant permissions later, then run: wh restart"
        fi
    done
fi

PERMISSIONS_OK=false
if [ "$AX_OK" = "yes" ] && [ "$MIC_OK" = "yes" ]; then
    PERMISSIONS_OK=true
    log_ok "All permissions granted"
fi

# ============================================================================
# Start the service
# ============================================================================

log_step "Starting Local Whisper..."

# Rewrite plist with RunAtLoad=true for login auto-start
write_plist "true"
launchctl load "$PLIST_PATH" 2>/dev/null || true
launchctl start com.local-whisper 2>/dev/null || true
sleep 2

if pgrep -f "wh _run" > /dev/null 2>&1; then
    _SVC_PID=$(pgrep -f "wh _run" | head -1)
    log_ok "Service running (pid $_SVC_PID)"
else
    log_warn "Service not yet running. Check: wh log"
fi

# Shell alias
WH_ALIAS="alias wh='$VENV_DIR/bin/wh'"
touch "$HOME/.zshrc"

for RC in "$HOME/.zshrc" "$HOME/.bashrc"; do
    if [[ -f "$RC" ]] && ! grep -q "alias wh=" "$RC" 2>/dev/null; then
        echo "" >> "$RC"
        echo "# Local Whisper CLI" >> "$RC"
        echo "$WH_ALIAS" >> "$RC"
    fi
done

if command -v fish &>/dev/null && [[ -d "$HOME/.config/fish" ]]; then
    FISH_CONFIG="$HOME/.config/fish/config.fish"
    if ! grep -q "alias wh=" "$FISH_CONFIG" 2>/dev/null; then
        log_info "Fish: add manually: alias wh='$VENV_DIR/bin/wh'"
    fi
fi

# ============================================================================
# Done
# ============================================================================

echo ""
if [ "$PERMISSIONS_OK" = "true" ]; then
    echo -e "${GREEN}${BOLD}  ✓ Setup complete.${NC}"
else
    echo -e "${YELLOW}${BOLD}  ⚠ Setup complete (permissions pending)${NC}"
    echo -e "  ${DIM}Grant missing permissions in System Settings, then: ${NC}${BOLD}wh restart${NC}"
fi
echo ""
echo -e "  ${BOLD}Usage:${NC} Double-tap ${YELLOW}Right Option (⌥)${NC} → speak → tap to stop"
echo -e "  ${BOLD}TTS:${NC}   Select text → ${YELLOW}⌥T${NC} to hear it aloud"
echo -e "  ${BOLD}CLI:${NC}   ${DIM}wh${NC} (manage service)  ${DIM}wh whisper \"text\"${NC} (speak)"
echo ""
echo -e "  ${DIM}Starts automatically at login. Run 'wh doctor' if anything feels off.${NC}"
echo ""
