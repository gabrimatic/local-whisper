# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Configuration schema: constants, defaults, and dataclasses.
"""

import math
from dataclasses import dataclass, field
from pathlib import Path
from typing import Literal

CONFIG_DIR = Path.home() / ".whisper"
CONFIG_FILE = CONFIG_DIR / "config.toml"

# Available grammar backends
GRAMMAR_BACKENDS = ("ollama", "apple_intelligence", "lm_studio")
GrammarBackendType = Literal["ollama", "apple_intelligence", "lm_studio"]

# Keys accepted as the recording trigger ([hotkey] key).
VALID_HOTKEY_KEYS = frozenset({
    "alt_r", "alt_l", "ctrl_r", "ctrl_l", "cmd_r", "cmd_l",
    "shift_r", "shift_l", "caps_lock",
    "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11", "f12",
})

# Default transcription prompt. Empty by default to avoid confusing Whisper.
# Whisper's prompt parameter is meant for vocabulary hints only, not conversational context.
DEFAULT_WHISPER_PROMPT = ""

# Kokoro voice used when none is set. af_heart is the only voice Kokoro
# grades A: warm, natural American English.
DEFAULT_TTS_VOICE = "af_heart"

# Speaking rate range for text-to-speech. 1.0 is the voice's natural pace;
# outside this range Kokoro slurs (slow) or clips words (fast).
TTS_SPEED_MIN = 0.5
TTS_SPEED_MAX = 2.0


def parse_tts_speed(value) -> float:
    """Return ``value`` as a speaking rate, or raise ValueError with a readable reason."""
    if isinstance(value, bool):
        raise ValueError(f"Speed must be a number from {TTS_SPEED_MIN} to {TTS_SPEED_MAX}, got {value!r}.")
    try:
        speed = float(value)
    except (TypeError, ValueError):
        raise ValueError(
            f"Speed must be a number from {TTS_SPEED_MIN} to {TTS_SPEED_MAX}, got {value!r}."
        ) from None
    if not math.isfinite(speed) or not TTS_SPEED_MIN <= speed <= TTS_SPEED_MAX:
        raise ValueError(
            f"Speed must be from {TTS_SPEED_MIN} to {TTS_SPEED_MAX} (1.0 is normal), got {value}."
        )
    return speed


# Default configuration
DEFAULT_CONFIG = """# Local Whisper Configuration
# Edit this file to customize behavior

[hotkey]
# Key to use for recording trigger
# Options: alt_r, alt_l, ctrl_r, ctrl_l, cmd_r, cmd_l, shift_r, shift_l, caps_lock, f1-f12
key = "alt_r"

# Double-tap threshold in seconds (how fast you need to tap twice)
double_tap_threshold = 0.4

# How long (seconds) the key must stay held before hold-to-record starts.
# 0 uses double_tap_threshold, so tuning one keeps the historic behavior.
hold_threshold = 0.0

[transcription]
# Transcription engine: "parakeet_v3" (default, multilingual),
# "qwen3_asr" (auto-detect), "mlx" (more on-device models), "whisperkit",
# "apple_speech" (macOS 26+), or "remote" (a model hosted on another
# machine or a cloud service)
engine = "parakeet_v3"

[parakeet_v3]
# Parakeet-TDT model: a Hugging Face repo id (downloaded to
# ~/.whisper/models) or the path of a folder that already holds the model.
# The default v3 checkpoint covers English and 24 European languages.
model = "mlx-community/parakeet-tdt-0.6b-v3"

# Transcription timeout in seconds (0 = no limit)
timeout = 0

# Chunk duration (seconds) for long audio. 0 disables chunking (requires
# local_attention for very long recordings). Default 120s matches upstream CLI.
chunk_duration = 120.0

# Overlap (seconds) between consecutive chunks. Default 15s.
overlap_duration = 15.0

# Decoding strategy: "greedy" or "beam" (beam uses more CPU, slight quality gain)
decoding = "greedy"

# Beam decoding parameters (only used when decoding = "beam")
beam_size = 5
length_penalty = 0.013
patience = 3.5
duration_reward = 0.67

# Local attention reduces peak memory for long unchunked audio.
# Leave false unless you disable chunking and need full-session context.
local_attention = false
local_attention_context_size = 256

[qwen3_asr]
# Higher-quality default. Use mlx-community/Qwen3-ASR-0.6B-bf16 for
# lower memory use and latency. A folder path also works.
model = "mlx-community/Qwen3-ASR-1.7B-bf16"

# Use enabled Vocabulary replacement rules as model-native context/hotwords.
# Context is built locally and capped at 4096 characters per request.
use_vocabulary = true

# Transcription timeout in seconds (0 = no limit)
timeout = 0

# Decoding parameters
temperature = 0.0
top_p = 1.0
top_k = 0
repetition_context_size = 100
repetition_penalty = 1.2
chunk_duration = 1200.0
max_tokens = 0

[mlx]
# More on-device models through the MLX runtime. Used when
# [transcription] engine = "mlx".
#
# model is one of:
#   "fluid-speech-pro"        English and 24 European languages, most accurate
#   "whisper-large-v3-turbo"  99 languages, including Persian
#   "nemotron-unified"        smallest download, 25 European languages
#   a Hugging Face repo id of an MLX speech-to-text model
#   the path of a folder that already holds such a model
model = "fluid-speech-pro"

# Language code (en, de, fa, ...) or "auto". Models that cannot detect the
# language need a code.
language = "auto"

# Let the model drop fillers and repeated words itself, when it can
# (Fluid Speech Pro). Language-aware, unlike the English-only filler list.
clean_mode = true

# Pass enabled Vocabulary spellings to models that accept hints (Whisper).
use_vocabulary = true

# Transcription timeout in seconds (0 = no limit)
timeout = 0

[apple_speech]
# SpeechTranscriber requires an explicit BCP-47 locale; it does not auto-detect.
locale = "en-US"

# Native helper timeout in seconds (0 = no limit)
timeout = 0

[whisper]
# WhisperKit server URL
url = "http://localhost:50060/v1/audio/transcriptions"
check_url = "http://localhost:50060/"

# WhisperKit model to use. Argmax recommends this variant for maximum
# multilingual accuracy across iOS and macOS.
model = "large-v3-v20240930_626MB"

# Language code (en, fa, es, fr, de, etc. or "auto" for detection)
language = "auto"

# Transcription timeout in seconds (no limit)
timeout = 0

# Optional vocabulary hint for transcription.
# Whisper's prompt parameter is meant for vocabulary hints (technical terms, names)
# NOT conversational context. Using conversational prompts causes truncated or empty results.
# Leave empty unless you need to hint specific vocabulary.
prompt = ""

# Decoding temperature (0.0 = greedy/deterministic, higher = more random)
temperature = 0.0

# Compression ratio threshold for fallback (higher = more tolerant of repetition)
compression_ratio_threshold = 2.4

# Probability threshold below which a segment is considered silence
no_speech_threshold = 0.6

# Log probability threshold for fallback (lower = stricter)
logprob_threshold = -1.0

# Number of temperature fallback steps before giving up
temperature_fallback_count = 5

# Prompt preset for transcription context ("none", "technical", "dictation", "custom")
prompt_preset = "none"

[remote]
# A speech-to-text model hosted somewhere else: a cloud provider, a server on
# your network, or another app on this Mac. Used only when
# [transcription] engine = "remote". With a server that is not on this Mac,
# each recording is uploaded to it.
#
# Server address. The base URL of an OpenAI-compatible API, for example
# "https://api.openai.com/v1" or "http://192.168.1.20:8000/v1". A full
# ".../audio/transcriptions" URL also works. https:// is required for servers
# on the internet; http:// is accepted for this Mac and private addresses.
base_url = ""

# Model name exactly as the server expects it.
model = ""

# Which preset the address came from ("custom" when typed by hand).
provider = "custom"

# Language code (en, de, fa, ...) or "auto" to let the server detect it.
language = "auto"

# Optional spelling hints sent with each request (names, technical terms).
prompt = ""

# Also send enabled Vocabulary spellings as hints.
use_vocabulary = true

# Seconds to wait for the server to answer one request (0 = 120).
timeout = 120

# Largest upload the server accepts, in MB. Longer recordings are split.
max_upload_mb = 24

# Longest audio sent in one request, in seconds. Longer recordings are split
# at a pause. 0 disables the time limit (the size limit still applies).
max_chunk_seconds = 600

# The API key is not stored in this file. Save it with `lw remote key` or in
# Settings; it is kept in the macOS Keychain.

[grammar]
# Grammar correction backend: "apple_intelligence", "ollama", or "lm_studio"
backend = "apple_intelligence"

# Enable/disable grammar correction
enabled = false

[ollama]
# Ollama server URL
url = "http://localhost:11434/api/generate"
check_url = "http://localhost:11434/"

# Model for grammar correction
model = "gemma3:4b-it-qat"

# Maximum characters per grammar chunk (0 = no limit)
max_chars = 0

# Maximum tokens to predict (0 = no limit, uses model default)
max_predict = 0

# Context window size for grammar requests (0 = use model default)
num_ctx = 0

# Keep model hot in memory between requests (e.g. "30s", "5m", "1h", "-1" for indefinite)
keep_alive = "60m"

# Grammar correction timeout in seconds (0 = no limit)
timeout = 0

# Unload model from memory when app exits (false keeps Ollama hot for other uses)
unload_on_exit = false

[apple_intelligence]
# Maximum characters per grammar chunk (0 = no limit)
max_chars = 0

# Grammar correction timeout in seconds (0 = no limit)
timeout = 0

[lm_studio]
# LM Studio server URL (OpenAI-compatible endpoint)
url = "http://localhost:1234/v1/chat/completions"
check_url = "http://localhost:1234/"

# Model to use (recommended: google/gemma-3-4b)
model = "google/gemma-3-4b"

# Maximum characters per grammar chunk (0 = no limit)
max_chars = 0

# Maximum tokens to generate (0 = no limit, uses default 2048)
max_tokens = 0

# Grammar correction timeout in seconds (0 = no limit)
timeout = 0

[audio]
# Sample rate in Hz
sample_rate = 16000

# Minimum recording duration in seconds
min_duration = 0

# Maximum recording duration in seconds (no limit)
max_duration = 0

# Minimum RMS level to consider as speech (0.0-1.0)
min_rms = 0.005

# Enable voice activity detection to trim silence
vad_enabled = true

# Apply noise reduction before transcription
noise_reduction = true

# Normalize audio levels before transcription
normalize_audio = true

# Seconds of audio to buffer before the hotkey press (captures lead-in)
# Set to 0.0 to disable (default). Set to e.g. 0.2 to capture 200ms before the hotkey.
# Note: enabling this keeps the microphone active between recordings.
pre_buffer = 0.0

[service]
# Minutes of inactivity before unloading ML models from RAM (0 = never unload)
idle_unload_minutes = 20

[ui]
# Show floating overlay window during recording
show_overlay = true

# Overlay opacity (0.0-1.0, where 1.0 is fully opaque)
overlay_opacity = 0.92

# Play sound effects
sounds_enabled = true

# Show macOS notifications on completion/error
notifications_enabled = false

# Paste every dictation at the cursor after transcription completes.
# Hold-to-record always pastes, even when this is false.
auto_paste = false

[backup]
# Backup directory
directory = "~/.whisper"

# Maximum number of history entries to keep (for both text and audio)
history_limit = 100

[shortcuts]
# Enable/disable keyboard shortcuts for text transformation
enabled = true

# Shortcut for proofreading (fix spelling, grammar, punctuation only)
# Note: Use ctrl+shift instead of alt+shift because Option+Shift+letter
# produces special characters on macOS (e.g., Opt+Shift+G types ˝)
# Supported: ctrl/alt/shift/cmd + a-z, 0-9, f1-f12, or common punctuation.
# Set a shortcut to "" to disable that action.
proofread = "ctrl+shift+g"

# Shortcut for rewriting (improve readability while preserving meaning)
rewrite = "ctrl+shift+r"

# Shortcut for prompt engineering (optimize text as LLM prompt)
prompt_engineer = "ctrl+shift+p"

# Paste the transformed text over the selection when done. The result is
# always copied to the clipboard as well, so nothing is lost if the paste
# lands nowhere. Set to false to only copy.
paste_result = true

[tts]
# Text-to-Speech: select text in any app and press the shortcut to hear it read aloud.
# Activating this downloads the Kokoro voice model (about 360 MB) on first use and requires
# espeak-ng (system) plus en_core_web_sm (spaCy). Run ./setup.sh while enabled to
# pre-fetch everything.
enabled = false

# Voice model: "kokoro" (Kokoro-82M, many languages, adjustable speed),
# "phonon" (Phonon 31M, English, the fastest and lightest) or "ming"
# (Ming-3.0 TTS 0.5B, the most natural, 7 languages, 3 GB download).
provider = "kokoro"

# Shortcut to trigger/stop speech (alt = Option key on macOS)
speak_shortcut = "alt+t"

[kokoro_tts]
# Kokoro model from mlx-community (downloaded by setup.sh, runs fully offline)
model = "mlx-community/Kokoro-82M-bf16"

# Voice preset. The prefix encodes language and gender (af = American female,
# am = American male, bf = British female, bm = British male). The most
# natural voices: af_heart (default), af_bella, af_nicole, bf_emma.
# List every voice on this Mac with: lw whisper --voices
voice = "af_heart"

# Speaking rate: 1.0 is the voice's natural pace, 0.5 is half speed, 2.0 is
# double. Allowed range 0.5 to 2.0. lw whisper --speed overrides it per call.
speed = 1.0

[phonon_tts]
# Phonon 31M by Gradium (Apache 2.0): English, starts speaking at once.
model = "gradium/phonon-31m-en"

# One of the English voices, for example Easton, Zoey, Harper, Miles or Freya.
# List them with: lw whisper --voices (while Phonon is the voice model)
voice = "Easton"

[ming_tts]
# Ming-3.0 TTS 0.5B by inclusionAI (MIT): the most natural voice here.
# English, German, Spanish, French, Korean, Japanese and Chinese.
model = "mlx-community/Ming-3.0-tts-0.5B-bf16"

# US_James, US_Emma, US_Stella, UK_George or UK_Charlotte.
voice = "US_Emma"

[replacements]
# Apply text replacements after transcription (and grammar correction if enabled).
# Useful for fixing words the model consistently gets wrong, expanding abbreviations,
# or enforcing specific spelling of names and terms.
enabled = false

# Replacement rules: "spoken form" = "replacement"
# Matching is case-insensitive and respects word boundaries.
[replacements.rules]
# "open ai" = "OpenAI"
# "chat gpt" = "ChatGPT"
# "eye phone" = "iPhone"

[dictation]
# Voice dictation commands (say "new line", "period", "comma", etc. and the
# spoken phrase is replaced with the literal punctuation or whitespace).
# Defaults: new line, new paragraph, period, comma, question mark,
# exclamation mark, colon, semicolon, dash, hyphen, ellipsis, open/close paren,
# open/close quote, scratch that, strike that.
enabled = true

# Remove high-confidence speech fillers ("um", "uh", "ah", "er", pause-like
# "oh") before grammar correction. The filler list is English; turn this off
# when dictating in languages where those are real words (German "er"/"um").
strip_fillers = true

# Custom overrides and additions. The value is the literal replacement,
# so use \\n for newline, "" to drop a filler word.
[dictation.commands]
# "next bullet" = "\\n- "
# "smiley" = " :)"
"""


@dataclass
class TranscriptionConfig:
    engine: str = "parakeet_v3"


@dataclass
class ParakeetConfig:
    model: str = "mlx-community/parakeet-tdt-0.6b-v3"
    timeout: int = 0
    chunk_duration: float = 120.0
    overlap_duration: float = 15.0
    decoding: str = "greedy"  # "greedy" or "beam"
    beam_size: int = 5
    length_penalty: float = 0.013
    patience: float = 3.5
    duration_reward: float = 0.67
    local_attention: bool = False
    local_attention_context_size: int = 256


@dataclass
class Qwen3ASRConfig:
    model: str = "mlx-community/Qwen3-ASR-1.7B-bf16"
    use_vocabulary: bool = True
    timeout: int = 0
    temperature: float = 0.0
    top_p: float = 1.0
    top_k: int = 0
    repetition_context_size: int = 100
    repetition_penalty: float = 1.2
    chunk_duration: float = 1200.0
    max_tokens: int = 0


@dataclass
class MLXConfig:
    """Models run through the general MLX speech runtime."""
    model: str = "fluid-speech-pro"
    language: str = "auto"
    clean_mode: bool = True
    use_vocabulary: bool = True
    timeout: int = 0


@dataclass
class AppleSpeechConfig:
    """Apple SpeechTranscriber settings."""
    locale: str = "en-US"
    timeout: int = 0


@dataclass
class RemoteConfig:
    """A transcription model hosted on another machine or service."""
    base_url: str = ""
    model: str = ""
    provider: str = "custom"
    language: str = "auto"
    prompt: str = ""
    use_vocabulary: bool = True
    timeout: int = 120
    max_upload_mb: int = 24
    max_chunk_seconds: int = 600


@dataclass
class HotkeyConfig:
    key: str = "alt_r"
    double_tap_threshold: float = 0.4
    hold_threshold: float = 0.0  # 0 = use double_tap_threshold

    @property
    def effective_hold_threshold(self) -> float:
        return self.hold_threshold if self.hold_threshold > 0 else self.double_tap_threshold


@dataclass
class WhisperConfig:
    url: str = "http://localhost:50060/v1/audio/transcriptions"
    check_url: str = "http://localhost:50060/"
    model: str = "large-v3-v20240930_626MB"
    language: str = "auto"
    timeout: int = 0
    prompt: str = DEFAULT_WHISPER_PROMPT
    temperature: float = 0.0
    compression_ratio_threshold: float = 2.4
    no_speech_threshold: float = 0.6
    logprob_threshold: float = -1.0
    temperature_fallback_count: int = 5
    prompt_preset: str = "none"


@dataclass
class GrammarConfig:
    """Grammar correction settings."""
    backend: GrammarBackendType = "apple_intelligence"
    enabled: bool = False


@dataclass
class OllamaConfig:
    """Ollama-specific grammar settings."""
    url: str = "http://localhost:11434/api/generate"
    check_url: str = "http://localhost:11434/"
    model: str = "gemma3:4b-it-qat"
    max_chars: int = 0
    max_predict: int = 0
    num_ctx: int = 0
    keep_alive: str = "60m"
    timeout: int = 0
    unload_on_exit: bool = False


@dataclass
class AppleIntelligenceConfig:
    """Apple Intelligence-specific grammar settings."""
    max_chars: int = 0
    timeout: int = 0


@dataclass
class LMStudioConfig:
    """LM Studio-specific grammar settings."""
    url: str = "http://localhost:1234/v1/chat/completions"
    check_url: str = "http://localhost:1234/"
    model: str = "google/gemma-3-4b"
    max_chars: int = 0
    max_tokens: int = 0
    timeout: int = 0


@dataclass
class AudioConfig:
    sample_rate: int = 16000
    min_duration: float = 0
    max_duration: int = 0
    min_rms: float = 0.005
    vad_enabled: bool = True
    noise_reduction: bool = True
    normalize_audio: bool = True
    pre_buffer: float = 0.0


@dataclass
class ServiceConfig:
    """Service-level lifecycle settings."""
    idle_unload_minutes: int = 20


@dataclass
class UIConfig:
    show_overlay: bool = True
    overlay_opacity: float = 0.92
    sounds_enabled: bool = True
    notifications_enabled: bool = False
    auto_paste: bool = False


@dataclass
class BackupConfig:
    directory: str = "~/.whisper"
    history_limit: int = 100

    @property
    def path(self) -> Path:
        return Path(self.directory).expanduser()


@dataclass
class ShortcutsConfig:
    """Keyboard shortcut configuration."""
    enabled: bool = True
    proofread: str = "ctrl+shift+g"
    rewrite: str = "ctrl+shift+r"
    prompt_engineer: str = "ctrl+shift+p"
    paste_result: bool = True


@dataclass
class TTSConfig:
    """Text-to-Speech configuration."""
    enabled: bool = False
    provider: str = "kokoro"
    speak_shortcut: str = "alt+t"


@dataclass
class KokoroTTSConfig:
    """Kokoro TTS provider configuration."""
    model: str = "mlx-community/Kokoro-82M-bf16"
    voice: str = DEFAULT_TTS_VOICE
    speed: float = 1.0


@dataclass
class PhononTTSConfig:
    """Phonon TTS provider configuration."""
    model: str = "gradium/phonon-31m-en"
    voice: str = "Easton"


@dataclass
class MingTTSConfig:
    """Ming-3.0 TTS provider configuration."""
    model: str = "mlx-community/Ming-3.0-tts-0.5B-bf16"
    voice: str = "US_Emma"


@dataclass
class ReplacementsConfig:
    """Post-transcription text replacement rules."""
    enabled: bool = False
    rules: dict = field(default_factory=dict)  # {"spoken form": "replacement"}


@dataclass
class DictationConfig:
    """Voice dictation command configuration.

    When enabled, spoken phrases like "new line", "period", "comma", etc.
    are replaced with the corresponding punctuation or whitespace before
    grammar correction runs. The full default set lives in
    ``dictation_commands.DEFAULT_COMMANDS``; entries in ``commands`` here
    add to or override those defaults.
    """
    enabled: bool = True
    strip_fillers: bool = True
    commands: dict = field(default_factory=dict)


@dataclass
class Config:
    hotkey: HotkeyConfig = field(default_factory=HotkeyConfig)
    transcription: TranscriptionConfig = field(default_factory=TranscriptionConfig)
    parakeet: ParakeetConfig = field(default_factory=ParakeetConfig)
    qwen3_asr: Qwen3ASRConfig = field(default_factory=Qwen3ASRConfig)
    mlx: MLXConfig = field(default_factory=MLXConfig)
    apple_speech: AppleSpeechConfig = field(default_factory=AppleSpeechConfig)
    whisper: WhisperConfig = field(default_factory=WhisperConfig)
    remote: RemoteConfig = field(default_factory=RemoteConfig)
    grammar: GrammarConfig = field(default_factory=GrammarConfig)
    ollama: OllamaConfig = field(default_factory=OllamaConfig)
    apple_intelligence: AppleIntelligenceConfig = field(default_factory=AppleIntelligenceConfig)
    lm_studio: LMStudioConfig = field(default_factory=LMStudioConfig)
    audio: AudioConfig = field(default_factory=AudioConfig)
    service: ServiceConfig = field(default_factory=ServiceConfig)
    ui: UIConfig = field(default_factory=UIConfig)
    backup: BackupConfig = field(default_factory=BackupConfig)
    shortcuts: ShortcutsConfig = field(default_factory=ShortcutsConfig)
    tts: TTSConfig = field(default_factory=TTSConfig)
    kokoro_tts: KokoroTTSConfig = field(default_factory=KokoroTTSConfig)
    phonon_tts: PhononTTSConfig = field(default_factory=PhononTTSConfig)
    ming_tts: MingTTSConfig = field(default_factory=MingTTSConfig)
    replacements: ReplacementsConfig = field(default_factory=ReplacementsConfig)
    dictation: DictationConfig = field(default_factory=DictationConfig)
