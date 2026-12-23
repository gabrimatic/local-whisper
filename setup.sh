#!/bin/bash
# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
#
# Local Whisper setup
# Installs Local Whisper from this checkout, with its selected model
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
echo -e "  ${DIM}3. Puts Local Whisper into Applications and opens it.${NC}"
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
LW_BIN="$VENV_DIR/bin/lw"
[[ -x "$LW_BIN" ]] || fail "Install finished, but the lw command is missing"
if [[ "$MACOS_MAJOR" -ge 26 ]]; then
    log_ok "Package installed (with Apple Intelligence)"
else
    log_ok "Package installed"
fi

# The private Python copy that earlier versions ran the service with.
rm -f "$VENV_DIR/bin/local-whisper"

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
if HF_HUB_DISABLE_TELEMETRY=1 "$LW_BIN" _prepare_models; then
    log_ok "Model ready"
else
    log_warn "The model is not ready yet. It downloads when the service starts, or run: lw doctor --fix"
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
# App
# ============================================================================

log_step "Building the app..."

if [[ "$MACOS_MAJOR" -lt 26 ]]; then
    log_warn "The app needs macOS 26 or later. The engine runs without it on this Mac."
elif ! command -v swift &> /dev/null; then
    fail "Swift not found. Install Xcode or its Command Line Tools (xcode-select --install), then run this again."
elif "$LW_BIN" build; then
    log_ok "Local Whisper.app built"
else
    fail "The app could not be built (it needs the macOS 26 SDK or later)"
fi

# ============================================================================
# Command
# ============================================================================

# Not over another install's lw, such as Homebrew's: two installs that answer
# to one name are hard to tell apart.
if ! command -v lw &> /dev/null; then
    LW_ALIAS="alias lw='$LW_BIN'"
    touch "$HOME/.zshrc"
    for RC in "$HOME/.zshrc" "$HOME/.bashrc"; do
        if [[ -f "$RC" ]] && ! grep -q "alias lw=" "$RC" 2>/dev/null; then
            printf '\n# Local Whisper CLI\n%s\n' "$LW_ALIAS" >> "$RC"
        fi
    done
    if command -v fish &>/dev/null && [[ -d "$HOME/.config/fish" ]]; then
        log_info "Fish: add manually: alias lw='$LW_BIN'"
    fi
fi

# ============================================================================
# Start
# ============================================================================

log_step "Starting Local Whisper..."

# Puts the app into Applications, removes login entries of earlier versions
# and opens it. The app asks for its permissions itself.
"$LW_BIN" restart

echo ""
echo -e "${GREEN}${BOLD}  ✓ Setup complete.${NC}"
echo ""
echo -e "  Local Whisper is in your menu bar and in Applications, and opens at login."
echo -e "  Its welcome window asks for ${BOLD}Microphone${NC} and ${BOLD}Accessibility${NC}. Allow both."
echo ""
echo -e "  ${BOLD}Usage:${NC} Double-tap ${YELLOW}Right Option (⌥)${NC} → speak → tap to stop"
echo -e "  ${BOLD}TTS:${NC}   Select text → ${YELLOW}⌥T${NC} to hear it aloud"
echo -e "  ${BOLD}CLI:${NC}   ${DIM}lw${NC} (all commands)  ${DIM}lw whisper \"text\"${NC} (speak)"
echo ""
echo -e "  ${DIM}Run 'lw doctor' if anything feels off.${NC}"
echo ""
