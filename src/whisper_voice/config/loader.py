# SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
# Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.
"""
Configuration loader: reads config.toml and returns a Config instance.
"""

import dataclasses
import math
import sys
import threading
import tomllib
from urllib.parse import urlparse

from . import schema as _schema
from .schema import (
    DEFAULT_TTS_VOICE,
    Config,
    KokoroTTSConfig,
    MingTTSConfig,
    MLXConfig,
    PhononTTSConfig,
    RemoteConfig,
    ShortcutsConfig,
    TTSConfig,
    parse_tts_speed,
)


def _is_valid_url(url: str) -> bool:
    """Check if a string is a valid HTTP/HTTPS URL."""
    try:
        result = urlparse(url)
        return result.scheme in ("http", "https") and bool(result.netloc)
    except (ValueError, AttributeError):
        return False


def _validate_config(config: Config):
    """Validate and sanitize configuration values."""
    # URL validation
    if not _is_valid_url(config.whisper.url):
        print(f"Config warning: Invalid whisper URL '{config.whisper.url}', using default", file=sys.stderr)
        config.whisper.url = "http://localhost:50060/v1/audio/transcriptions"

    if not _is_valid_url(config.whisper.check_url):
        print(f"Config warning: Invalid whisper check_url '{config.whisper.check_url}', using default", file=sys.stderr)
        config.whisper.check_url = "http://localhost:50060/"

    # Ollama URL validation
    if not _is_valid_url(config.ollama.url):
        print(f"Config warning: Invalid ollama URL '{config.ollama.url}', using default", file=sys.stderr)
        config.ollama.url = "http://localhost:11434/api/generate"

    if not _is_valid_url(config.ollama.check_url):
        print(f"Config warning: Invalid ollama check_url '{config.ollama.check_url}', using default", file=sys.stderr)
        config.ollama.check_url = "http://localhost:11434/"

    # LM Studio URL validation
    if not _is_valid_url(config.lm_studio.url):
        print(f"Config warning: Invalid lm_studio URL '{config.lm_studio.url}', using default", file=sys.stderr)
        config.lm_studio.url = "http://localhost:1234/v1/chat/completions"

    if not _is_valid_url(config.lm_studio.check_url):
        print(f"Config warning: Invalid lm_studio check_url '{config.lm_studio.check_url}', using default", file=sys.stderr)
        config.lm_studio.check_url = "http://localhost:1234/"

    # Transcription engine validation — derive from the live registry so adding an
    # engine in engines/__init__.py alone enables it without touching the validator.
    from ..engines import ENGINE_REGISTRY
    valid_engines = tuple(ENGINE_REGISTRY.keys())
    if valid_engines and config.transcription.engine not in valid_engines:
        default_engine = "parakeet_v3" if "parakeet_v3" in valid_engines else valid_engines[0]
        print(
            f"Config warning: Invalid transcription engine '{config.transcription.engine}', using '{default_engine}'",
            file=sys.stderr,
        )
        config.transcription.engine = default_engine

    # Grammar backend validation — same pattern against BACKEND_REGISTRY.
    from ..backends import BACKEND_REGISTRY
    valid_backends = tuple(BACKEND_REGISTRY.keys())
    if config.grammar.backend == "none":
        config.grammar.enabled = False
    elif config.grammar.enabled and valid_backends and config.grammar.backend not in valid_backends:
        default_backend = "apple_intelligence" if "apple_intelligence" in valid_backends else valid_backends[0]
        print(
            f"Config warning: Invalid grammar backend '{config.grammar.backend}', using '{default_backend}'",
            file=sys.stderr,
        )
        config.grammar.backend = default_backend

    # Parakeet validation
    if config.parakeet.decoding not in ("greedy", "beam"):
        print(
            f"Config warning: Invalid parakeet_v3 decoding '{config.parakeet.decoding}', using 'greedy'",
            file=sys.stderr,
        )
        config.parakeet.decoding = "greedy"
    if config.parakeet.chunk_duration < 0:
        config.parakeet.chunk_duration = 0.0
    if config.parakeet.overlap_duration < 0:
        config.parakeet.overlap_duration = 0.0
    if config.parakeet.beam_size < 1:
        config.parakeet.beam_size = 5

    if not isinstance(config.apple_speech.locale, str) or not config.apple_speech.locale.strip():
        print(
            "Config warning: Apple SpeechTranscriber locale is empty, using 'en-US'",
            file=sys.stderr,
        )
        config.apple_speech.locale = "en-US"
    else:
        config.apple_speech.locale = (
            config.apple_speech.locale.strip().replace("_", "-")
        )
    if not isinstance(config.apple_speech.timeout, (int, float)) or config.apple_speech.timeout < 0:
        config.apple_speech.timeout = 0

    # MLX model library validation.
    mlx_defaults = MLXConfig()
    for field_name in ("model", "language"):
        value = getattr(config.mlx, field_name)
        if not isinstance(value, str) or not value.strip():
            print(f"Config warning: [mlx] {field_name} must be text. Using the default.", file=sys.stderr)
            setattr(config.mlx, field_name, getattr(mlx_defaults, field_name))
        else:
            setattr(config.mlx, field_name, value.strip())
    for field_name in ("clean_mode", "use_vocabulary"):
        if not isinstance(getattr(config.mlx, field_name), bool):
            print(f"Config warning: [mlx] {field_name} must be true or false. Using the default.", file=sys.stderr)
            setattr(config.mlx, field_name, getattr(mlx_defaults, field_name))
    if isinstance(config.mlx.timeout, bool) or not isinstance(config.mlx.timeout, (int, float)) or config.mlx.timeout < 0:
        config.mlx.timeout = 0
    config.mlx.timeout = int(config.mlx.timeout)

    # Remote server validation. Text fields must be text and limits must be
    # sane numbers; whether the address itself is usable is decided by the
    # engine, which reports a precise reason instead of silently resetting it.
    remote_defaults = RemoteConfig()
    for field_name in ("base_url", "model", "provider", "language", "prompt"):
        value = getattr(config.remote, field_name)
        if not isinstance(value, str):
            print(
                f"Config warning: [remote] {field_name} must be text. Using the default.",
                file=sys.stderr,
            )
            setattr(config.remote, field_name, getattr(remote_defaults, field_name))
        else:
            setattr(config.remote, field_name, value.strip())
    if not config.remote.language:
        config.remote.language = "auto"
    if not config.remote.provider:
        config.remote.provider = "custom"
    if not isinstance(config.remote.use_vocabulary, bool):
        print("Config warning: [remote] use_vocabulary must be true or false. Using the default.", file=sys.stderr)
        config.remote.use_vocabulary = remote_defaults.use_vocabulary
    for field_name, low, high in (
        ("timeout", 0, 3600),
        ("max_upload_mb", 1, 2000),
        ("max_chunk_seconds", 0, 7200),
    ):
        value = getattr(config.remote, field_name)
        if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
            print(f"Config warning: [remote] {field_name} must be a number. Using the default.", file=sys.stderr)
            value = getattr(remote_defaults, field_name)
        value = int(value)
        if value < low or value > high:
            print(
                f"Config warning: [remote] {field_name} must be between {low} and {high}. Using the default.",
                file=sys.stderr,
            )
            value = getattr(remote_defaults, field_name)
        setattr(config.remote, field_name, value)
    if 0 < config.remote.max_chunk_seconds < 30:
        config.remote.max_chunk_seconds = 30

    # Hotkey validation
    if config.hotkey.key not in _schema.VALID_HOTKEY_KEYS:
        print(f"Config warning: Invalid hotkey '{config.hotkey.key}', using 'alt_r'", file=sys.stderr)
        config.hotkey.key = "alt_r"

    if config.hotkey.double_tap_threshold <= 0:
        print("Config warning: double_tap_threshold must be positive, using 0.4", file=sys.stderr)
        config.hotkey.double_tap_threshold = 0.4

    if not isinstance(config.hotkey.hold_threshold, (int, float)) or config.hotkey.hold_threshold < 0:
        print("Config warning: hold_threshold must be 0 or positive, using 0", file=sys.stderr)
        config.hotkey.hold_threshold = 0.0

    # Audio validation
    # An absurd rate would make the pre-buffer allocation fail at startup.
    if not 8000 <= config.audio.sample_rate <= 192000:
        print("Config warning: sample_rate must be between 8000 and 192000, using 16000", file=sys.stderr)
        config.audio.sample_rate = 16000
    config.audio.sample_rate = int(config.audio.sample_rate)

    # Warn if sample rate is not Whisper-compatible (16000 Hz is standard)
    if config.audio.sample_rate != 16000:
        print(f"Config warning: sample_rate {config.audio.sample_rate} may not be compatible with Whisper (16000 recommended)", file=sys.stderr)

    if config.audio.min_duration < 0:
        config.audio.min_duration = 0

    # Ensure max_duration is non-negative and integer
    if isinstance(config.audio.max_duration, float):
        config.audio.max_duration = int(config.audio.max_duration)
    if config.audio.max_duration < 0:
        print("Config warning: max_duration cannot be negative, using 0 (unlimited)", file=sys.stderr)
        config.audio.max_duration = 0

    if not 0.0 <= config.audio.min_rms <= 1.0:
        print("Config warning: min_rms must be between 0.0 and 1.0, using 0.005", file=sys.stderr)
        config.audio.min_rms = 0.005

    # pre_buffer: clamp to 0.0-1.0
    if config.audio.pre_buffer < 0.0:
        config.audio.pre_buffer = 0.0
    elif config.audio.pre_buffer > 1.0:
        config.audio.pre_buffer = 1.0

    # Whisper decoding parameters
    if not 0.0 <= config.whisper.temperature <= 1.0:
        print("Config warning: whisper temperature must be between 0.0 and 1.0, using 0.0", file=sys.stderr)
        config.whisper.temperature = 0.0

    if config.whisper.compression_ratio_threshold <= 0:
        print("Config warning: compression_ratio_threshold must be positive, using 2.4", file=sys.stderr)
        config.whisper.compression_ratio_threshold = 2.4

    if not 0.0 <= config.whisper.no_speech_threshold <= 1.0:
        print("Config warning: no_speech_threshold must be between 0.0 and 1.0, using 0.6", file=sys.stderr)
        config.whisper.no_speech_threshold = 0.6

    if config.whisper.temperature_fallback_count < 0:
        print("Config warning: temperature_fallback_count cannot be negative, using 5", file=sys.stderr)
        config.whisper.temperature_fallback_count = 5

    _valid_prompt_presets = ("none", "technical", "dictation", "custom")
    if config.whisper.prompt_preset not in _valid_prompt_presets:
        print(f"Config warning: invalid prompt_preset '{config.whisper.prompt_preset}', using 'none'", file=sys.stderr)
        config.whisper.prompt_preset = "none"

    # Backup validation
    if not isinstance(config.backup.history_limit, int) or config.backup.history_limit < 1:
        print("Config warning: history_limit must be a positive integer, using 100", file=sys.stderr)
        config.backup.history_limit = 100
    elif config.backup.history_limit > 1000:
        print("Config warning: history_limit clamped to 1000", file=sys.stderr)
        config.backup.history_limit = 1000

    # UI validation
    if not 0.0 <= config.ui.overlay_opacity <= 1.0:
        print("Config warning: overlay_opacity must be between 0.0 and 1.0, using 0.92", file=sys.stderr)
        config.ui.overlay_opacity = 0.92

    # Service validation
    if type(config.service.idle_unload_minutes) is not int or config.service.idle_unload_minutes < 0:
        print("Config warning: idle_unload_minutes must be 0 or a positive integer, using 20", file=sys.stderr)
        config.service.idle_unload_minutes = 20

    # Shortcuts / TTS / replacements / dictation validation. These sections
    # previously escaped validation entirely: a string "false" is truthy, a
    # non-string shortcut crashes the parser, and junk rule keys pollute the
    # replacement pass.
    for section_name, obj, flag in (
        ("shortcuts", config.shortcuts, "enabled"),
        ("shortcuts", config.shortcuts, "paste_result"),
        ("tts", config.tts, "enabled"),
        ("replacements", config.replacements, "enabled"),
        ("dictation", config.dictation, "enabled"),
        ("dictation", config.dictation, "strip_fillers"),
        ("qwen3_asr", config.qwen3_asr, "use_vocabulary"),
    ):
        value = getattr(obj, flag)
        if not isinstance(value, bool):
            print(
                f"Config warning: [{section_name}] {flag} must be true or false, "
                f"got {value!r} — using default",
                file=sys.stderr,
            )
            setattr(obj, flag, getattr(type(obj)(), flag))

    for field_name in ("proofread", "rewrite", "prompt_engineer"):
        value = getattr(config.shortcuts, field_name)
        if not isinstance(value, str):
            print(
                f"Config warning: [shortcuts] {field_name} must be a string, "
                f"got {value!r} — using default",
                file=sys.stderr,
            )
            setattr(config.shortcuts, field_name, getattr(ShortcutsConfig(), field_name))
    if not isinstance(config.tts.speak_shortcut, str):
        print("Config warning: [tts] speak_shortcut must be a string — using default", file=sys.stderr)
        config.tts.speak_shortcut = TTSConfig().speak_shortcut

    if config.tts.provider not in ("kokoro", "phonon", "ming"):
        print(
            f"Config warning: [tts] provider {config.tts.provider!r} is not kokoro, phonon or ming. Using kokoro.",
            file=sys.stderr,
        )
        config.tts.provider = "kokoro"
    for section, defaults in (("phonon_tts", PhononTTSConfig()), ("ming_tts", MingTTSConfig())):
        settings = getattr(config, section)
        for name in ("model", "voice"):
            value = getattr(settings, name)
            if not isinstance(value, str) or not value.strip():
                print(f"Config warning: [{section}] {name} is empty. Using {getattr(defaults, name)}.", file=sys.stderr)
                setattr(settings, name, getattr(defaults, name))
            else:
                setattr(settings, name, value.strip())

    voice = config.kokoro_tts.voice.strip() if isinstance(config.kokoro_tts.voice, str) else ""
    if not voice:
        print(f"Config warning: [kokoro_tts] voice is empty. Using {DEFAULT_TTS_VOICE}.", file=sys.stderr)
        voice = DEFAULT_TTS_VOICE
    config.kokoro_tts.voice = voice
    try:
        config.kokoro_tts.speed = parse_tts_speed(config.kokoro_tts.speed)
    except ValueError as exc:
        print(f"Config warning: [kokoro_tts] {exc} Using 1.0.", file=sys.stderr)
        config.kokoro_tts.speed = KokoroTTSConfig().speed

    cleaned_rules = {}
    for spoken, replacement in config.replacements.rules.items():
        key = str(spoken).strip()
        if not key:
            print("Config warning: ignoring replacement rule with empty spoken form", file=sys.stderr)
            continue
        cleaned_rules[key] = str(replacement)
    config.replacements.rules = cleaned_rules


def _backup_broken_config(error: Exception) -> None:
    """Preserve an unparseable config.toml before running on defaults.

    Without this, a single syntax error silently reverts every setting to
    defaults and the next config write may permanently overwrite the user's
    real file. The backup keeps the data recoverable and the mutation layer
    refuses to write while the live file is broken.
    """
    import shutil
    import time as _time
    try:
        # Every `lw` command and every service reload lands here while the
        # file stays broken. One copy of each broken version is enough.
        broken = _schema.CONFIG_FILE.read_bytes()
        backup = next(
            (
                existing
                for existing in sorted(_schema.CONFIG_FILE.parent.glob("config.toml.broken-*"))
                if existing.read_bytes() == broken
            ),
            None,
        )
        if backup is None:
            stamp = _time.strftime("%Y%m%d-%H%M%S")
            backup = _schema.CONFIG_FILE.with_name(f"config.toml.broken-{stamp}")
            counter = 2
            while backup.exists():
                # A different broken version saved in the same second.
                backup = _schema.CONFIG_FILE.with_name(f"config.toml.broken-{stamp}-{counter}")
                counter += 1
            shutil.copy2(_schema.CONFIG_FILE, backup)
        print(
            f"Config warning: running on DEFAULTS. Broken config backed up to {backup}. "
            "Fix ~/.whisper/config.toml (config writes are disabled until it parses).",
            file=sys.stderr,
        )
    except Exception as backup_err:
        print(f"Config backup failed: {backup_err}", file=sys.stderr)


def load_config() -> Config:
    """Load configuration from file, creating default if missing."""
    _schema.CONFIG_DIR.mkdir(parents=True, exist_ok=True)
    try:
        _schema.CONFIG_DIR.chmod(0o700)
    except OSError:
        pass

    if not _schema.CONFIG_FILE.exists():
        _schema.CONFIG_FILE.write_text(_schema.DEFAULT_CONFIG, encoding='utf-8')

    # Fix up legacy 0o644 configs written before we tightened perms.
    try:
        if (_schema.CONFIG_FILE.stat().st_mode & 0o777) != 0o600:
            _schema.CONFIG_FILE.chmod(0o600)
    except OSError:
        pass

    # Load and parse config
    data = {}
    try:
        content = _schema.CONFIG_FILE.read_text(encoding="utf-8")
        migrated = _migrate_legacy_default_engine(content)
        if migrated != content:
            _schema.CONFIG_FILE.write_text(migrated, encoding="utf-8")
            content = migrated
        data = tomllib.loads(content)
    except Exception as e:
        print(f"Config parse error: {e}", file=sys.stderr)
        _backup_broken_config(e)

    # A config file must never crash or crash-loop the service: anything
    # unexpected past parsing falls back to defaults with a warning.
    try:
        return _build_config(data)
    except Exception as e:
        print(f"Config warning: could not apply config.toml ({type(e).__name__}: {e}). Using defaults.", file=sys.stderr)
        config = Config()
        _validate_config(config)
        return config


# TOML table -> Config attribute. [remote] is loaded on its own below.
_SECTIONS = (
    ("hotkey", "hotkey"),
    ("transcription", "transcription"),
    ("parakeet_v3", "parakeet"),
    ("qwen3_asr", "qwen3_asr"),
    ("apple_speech", "apple_speech"),
    ("mlx", "mlx"),
    ("whisper", "whisper"),
    ("grammar", "grammar"),
    ("ollama", "ollama"),
    ("apple_intelligence", "apple_intelligence"),
    ("lm_studio", "lm_studio"),
    ("audio", "audio"),
    ("ui", "ui"),
    ("backup", "backup"),
    ("service", "service"),
    ("shortcuts", "shortcuts"),
    ("tts", "tts"),
    ("kokoro_tts", "kokoro_tts"),
    ("phonon_tts", "phonon_tts"),
    ("ming_tts", "ming_tts"),
    ("replacements", "replacements"),
    ("dictation", "dictation"),
)


def _value_fits(default, value) -> bool:
    """True when a TOML value has the type of the field's default.

    Numbers are interchangeable (int or float) but must be finite; bools are
    never numbers. Range checks stay in _validate_config.
    """
    if isinstance(default, bool):
        return isinstance(value, bool)
    if isinstance(default, (int, float)):
        return (
            isinstance(value, (int, float))
            and not isinstance(value, bool)
            and math.isfinite(value)
        )
    if isinstance(default, str):
        return isinstance(value, str)
    if isinstance(default, dict):
        return isinstance(value, dict)
    return True


def _load_section(config: Config, section: str, attr: str, raw) -> None:
    """Overlay one TOML table onto its dataclass, field by field."""
    if not isinstance(raw, dict):
        print(f"Config warning: [{section}] must be a table. Using defaults for it.", file=sys.stderr)
        return
    current = getattr(config, attr)
    updates = {}
    for f in dataclasses.fields(current):
        if f.name not in raw:
            continue
        value = raw[f.name]
        if not _value_fits(getattr(current, f.name), value):
            print(
                f"Config warning: [{section}] {f.name} has the wrong type ({value!r}). Using the default.",
                file=sys.stderr,
            )
            continue
        updates[f.name] = value
    setattr(config, attr, dataclasses.replace(current, **updates))


def _build_config(data: dict) -> Config:
    """Build a validated Config from parsed TOML data."""
    config = Config()

    for section, attr in _SECTIONS:
        if section in data:
            _load_section(config, section, attr, data[section])

    # Rule tables are flat {str: str}; keys and values are coerced to text.
    config.replacements.rules = {str(k): str(v) for k, v in config.replacements.rules.items()}
    config.dictation.commands = {str(k): str(v) for k, v in config.dictation.commands.items()}

    # Remote server settings
    if 'remote' in data and isinstance(data['remote'], dict):
        remote = data['remote']
        config.remote = RemoteConfig(
            base_url=remote.get('base_url', config.remote.base_url),
            model=remote.get('model', config.remote.model),
            provider=remote.get('provider', config.remote.provider),
            language=remote.get('language', config.remote.language),
            prompt=remote.get('prompt', config.remote.prompt),
            use_vocabulary=remote.get('use_vocabulary', config.remote.use_vocabulary),
            timeout=remote.get('timeout', config.remote.timeout),
            max_upload_mb=remote.get('max_upload_mb', config.remote.max_upload_mb),
            max_chunk_seconds=remote.get('max_chunk_seconds', config.remote.max_chunk_seconds),
        )

    # Validate and sanitize config values
    _validate_config(config)

    return config


def _migrate_legacy_default_engine(content: str) -> str:
    """Move untouched legacy configs from the old Qwen default to Parakeet."""
    legacy_marker = 'Transcription engine: "qwen3_asr" (default)'
    if legacy_marker not in content:
        return content
    if "[parakeet_v3]" in content:
        return content
    if "[transcription]" not in content or 'engine = "qwen3_asr"' not in content:
        return content

    content = content.replace(
        '# Transcription engine: "qwen3_asr" (default) or "whisperkit"\nengine = "qwen3_asr"',
        '# Transcription engine: "parakeet_v3" (default, multilingual),\n'
        '# "qwen3_asr" (auto-detect), or "whisperkit"\n'
        'engine = "parakeet_v3"',
        1,
    )
    if 'engine = "qwen3_asr"' in content:
        content = content.replace('engine = "qwen3_asr"', 'engine = "parakeet_v3"', 1)

    parakeet_section = '''\n[parakeet_v3]\n# Parakeet-TDT model from mlx-community. v3 is multilingual (EN + 24 EU),\n# tops the HuggingFace Open ASR Leaderboard.\nmodel = "mlx-community/parakeet-tdt-0.6b-v3"\ntimeout = 0\nchunk_duration = 120.0\noverlap_duration = 15.0\ndecoding = "greedy"\nbeam_size = 5\nlength_penalty = 0.013\npatience = 3.5\nduration_reward = 0.67\nlocal_attention = false\nlocal_attention_context_size = 256\n'''
    if "[qwen3_asr]" in content:
        content = content.replace("[qwen3_asr]", parakeet_section + "\n[qwen3_asr]", 1)
    else:
        content += parakeet_section
    return content


# Global config instance with thread-safe initialization
_config: Config | None = None
_config_lock = threading.Lock()


def get_config() -> Config:
    """Get the global configuration instance (thread-safe)."""
    global _config
    if _config is None:
        with _config_lock:
            # Double-check locking pattern for thread safety
            if _config is None:
                _config = load_config()
    return _config


def reload_config() -> Config:
    """Re-read config.toml and swap the global singleton.

    Used by the running service when an external writer (`lw replace`,
    `lw config`) changed the file: callers that read get_config() at use
    time pick the new values up immediately; long-lived holders must
    re-fetch and re-apply their own side effects.
    """
    global _config
    fresh = load_config()
    with _config_lock:
        _config = fresh
    return fresh
