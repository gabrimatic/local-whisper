<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="doc/logo/dark.svg">
    <img src="doc/logo/light.svg" alt="Local Whisper" height="64">
  </picture>
</h1>

[![License: PolyForm Strict 1.0.0](https://img.shields.io/badge/license-PolyForm%20Strict%201.0.0-lightgrey.svg)](LICENSE)
[![Platform: macOS | iOS | Android](https://img.shields.io/badge/platform-macOS%20%7C%20iOS%20%7C%20Android-lightgrey.svg)]()
[![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-required-blue.svg)]()
[![Python 3.11-3.12](https://img.shields.io/badge/Python-3.11--3.12-blue.svg)]()
[![Local-first](https://img.shields.io/badge/local--first-on--device-green.svg)]()

Local Whisper is a local-first speech-to-text app and dictation service for macOS, iOS, and Android. You use it where you already type: press a shortcut on macOS, speak, and get cleaned text copied or pasted. By default, your audio is transcribed on your own device.

On mobile, Local Whisper is both the recorder app and the keyboard. Record in the app, keep model packs and history on the phone, then use the keyboard to bring punctuation and Local Whisper actions into other text fields. Model-pack downloads can be stopped and resumed, and every file is checked against its checksum before a pack is marked ready.

iPhone transcribes on the device with WhisperKit Large v3 Turbo (Core ML) or Apple's SpeechTranscriber on supported iOS 26 devices. Android records local WAV audio and transcribes on the device through `sherpa_onnx` with Parakeet-TDT 0.6B, or Qwen3-ASR 0.6B for broader language coverage. Both can also use a remote server you set up; there is no automatic fallback to one.

Download the models once, then run them locally. Audio leaves your Mac only when you set up the remote engine with a server that is not on the Mac and select it; Local Whisper never falls back to a server on its own. No account. No telemetry.

Double-tap Right Option from any app to start recording and copy the result. Hold Right Option to record until release, then paste the result at the current cursor.

Use the menu bar for status, engine and grammar switching, history, settings, updates, and service controls. Parakeet-TDT v3 is the default macOS transcription engine.

Full documentation lives at [gabrimatic.github.io/local-whisper](https://gabrimatic.github.io/local-whisper/).

<p align="center">
  <img src="assets/hero.png" width="860" alt="Local Whisper macOS settings with Parakeet-TDT v3 active">
</p>

## Local Runtime

Local Whisper uses the network for setup, model downloads, and updates. After that, audio and transcript processing stays on your Mac. It reaches another machine only through a server you set up yourself: the remote transcription engine, or Ollama or LM Studio at an address on another machine. There is no automatic fallback to any server.

| Runtime path | Where it runs |
|--------------|---------------|
| Recording and audio cleanup | On device |
| Parakeet-TDT v3, Qwen3-ASR, and Model library transcription | In-process MLX |
| Apple SpeechTranscriber | On-device SpeechAnalyzer on supported macOS 26 and iOS 26 hardware |
| Android Parakeet-TDT v3 and Qwen3-ASR transcription | On-device sherpa-onnx |
| WhisperKit transcription | Local server on this Mac |
| Remote server transcription | The server you set up (this Mac, local network, or internet); off unless you select it |
| Grammar cleanup | Apple Intelligence on-device; Ollama or LM Studio on this Mac by default, or at an address you set |
| Text-to-speech | In-process Kokoro MLX |
| History and backups | `~/.whisper/` |

## At a Glance

Local Whisper is speech-to-text for the places you already type. Start recording with a global shortcut on macOS, clean the transcript locally, paste into any app, replay history, and use the mobile recorder plus keyboard for the same local workflow on iOS and Android.

| Surface | Runtime scope | Status |
|---------|---------------|--------|
| macOS global dictation | System-wide hotkey recording from any app, on-device transcription or a remote server you set up, grammar cleanup, replacements, selected-text shortcuts, Kokoro TTS, clipboard, and auto-paste output. | Ready. Parakeet-TDT v3 is the default engine. |
| macOS menu bar and overlay | Live status, engine and backend switching, history, saved audio, settings, updates, service controls, and recording and processing feedback. | Ready. |
| Flutter iOS app + keyboard | Record and transcribe in the app with WhisperKit Large v3 Turbo, Apple SpeechTranscriber, or a remote server you set up. Keep model packs and history on the phone, then use the native keyboard for punctuation and Verify. | WhisperKit and SpeechTranscriber paths wired and simulator-checked; not yet verified on a physical device. SpeechTranscriber requires supported iOS 26 hardware. |
| Flutter Android app + keyboard | Record locally in the app, transcribe on the device with sherpa-onnx model packs or with a remote server, and insert the latest transcript from the native input method. The Android app keeps the same local history, modes, setup, and model-pack flow. | Parakeet-TDT 0.6B and Qwen3-ASR 0.6B wired and emulator-checked; not yet verified on a physical device. |

<p align="center">
  <img src="assets/ios-important-screens.png" width="760" alt="Local Whisper iOS record, history, and modes screens">
</p>

## macOS Quick Start

Requirements: **Apple Silicon**, Microphone permission, and Accessibility permission. The app requires macOS 26 or later; on earlier macOS the engine runs without it (`brew services start local-whisper`).

Recommended setup:

```bash
curl -fsSL https://gabrimatic.github.io/local-whisper/install.sh | bash
```

Manual Homebrew setup:

```bash
brew install gabrimatic/local-whisper/local-whisper
lw setup
```

The Homebrew path installs Local Whisper, downloads the default Parakeet model, puts **Local Whisper** into Applications, and opens it. The app asks for Microphone and Accessibility under its own name and opens at login.

From source, unchanged and for your own use:

```bash
git clone https://github.com/gabrimatic/local-whisper.git
cd local-whisper
./setup.sh
```

The source setup script installs the exact dependency versions from `uv.lock` (it installs `uv` with Homebrew if needed), downloads the active transcription model (Parakeet by default) with the same downloader the app uses, builds the app, puts it into Applications, opens it, and creates the `lw` alias. Other models download in Settings or with `lw engine` when you switch to them, with progress, cancel, and resume. Kokoro downloads when text-to-speech is enabled.

### Service Controls

Local Whisper is one app in your menu bar. Open it from Applications like any other, or use these commands:

```bash
lw status    # Check whether Local Whisper is running
lw start     # Start it again
lw stop      # Stop it
lw restart   # Stop and start cleanly
lw log       # Open the live service log
lw doctor    # Check install, permissions, models, and service health
lw update    # Update Local Whisper, prepare models, and restart
```

`lw` is short for Local Whisper. It was called `wh` before 1.16, and `wh` still works.

Only one service can run at a time. This is shared across Homebrew and source installs, so starting Local Whisper from another Terminal or another install path will not create a second running service.

Details: [Installation](https://gabrimatic.github.io/local-whisper/reference/installation/).

| Action | Key |
|--------|-----|
| Start recording and copy result | Double-tap **Right Option** |
| Hold to record and paste result | Hold **Right Option** past double-tap threshold, then release |
| Stop double-tap recording | Tap **Right Option** or **Space** |
| Cancel | **Esc** |
| Read selected text aloud | **⌥T** |
| Stop speech | **⌥T** again or **Esc** |

---

## Features

- **Global dictation hotkey**: start recording from any app without focusing a Local Whisper window. Double-tap Right Option copies the final text by default; hold Right Option records until release and pastes the final text at the cursor.
- **On-device transcription** via in-process MLX for Parakeet-TDT v3, Qwen3-ASR, and the Model library (Cohere Transcribe 2.0 and 2.0 Nano, Fluid Speech Pro, Whisper large-v3 turbo, Nemotron), Apple SpeechAnalyzer/SpeechTranscriber on supported macOS 26 hardware, or WhisperKit through a server on this Mac.
- **Remote server, opt-in**: send recordings to a speech-to-text model on OpenAI, Groq, Mistral, or your own OpenAI-compatible server. Never the default, never a fallback; the API key stays in the macOS Keychain.
- **Model downloads** through one downloader: size and free-space check first, progress, cancel, resume after a cancel, a dropped connection, or a restart, and checksum verification. Dictation keeps working while another model downloads.
- **Grammar correction** via Apple Intelligence, Ollama, or LM Studio; optional. Ollama and LM Studio run on this Mac by default.
- **Text-to-speech** reads selected text aloud in any app with multiple voices and streaming playback through Kokoro MLX.
- **Text replacements** for spoken-to-corrected mappings.
- **Audio processing**: VAD, silence trimming, noise reduction, normalization.
- **Keyboard shortcuts** for proofreading, rewriting, and prompt engineering on selected text.
- **CLI**: `lw whisper`, `lw listen`, `lw transcribe` for scripting and automation; `lw models` and `lw remote` for models and the remote server.
- **Native macOS UI**: menu bar status/control, floating overlay, and settings window.
- **Mobile app and keyboards**: iOS and Android include the Flutter app plus native keyboard surfaces. Mobile manages model packs, local history (latest 500 entries, not in backups), modes, settings, clipboard output, and setup replay. The Android keyboard inserts the latest transcript.
- **Mobile models**: iPhone uses WhisperKit Large v3 Turbo or Apple SpeechTranscriber on supported iOS 26 hardware. Android uses sherpa-onnx with Parakeet-TDT 0.6B or Qwen3-ASR 0.6B for broader language coverage. These are on-device model packs; the remote server is a separate, opt-in choice with the same rules as the Mac.
- **No automatic fallback**: audio goes to a server only when you set one up and select it. No account, no telemetry.
- **Automatic backup** for every recording and transcription.

### Keyboard Shortcuts

| Shortcut | Action |
|----------|--------|
| **⌥T** | Read selected text aloud (again or Esc to stop) |
| **Ctrl+Shift+G** | Proofread selected text (rebindable in Settings → Shortcuts) |
| **Ctrl+Shift+R** | Rewrite selected text (rebindable) |
| **Ctrl+Shift+P** | Optimize selected text as an LLM prompt (rebindable) |

Results replace the selection in place by default and are always copied to the clipboard as a backup (`[shortcuts] paste_result`). Text-transform shortcuts require grammar correction to be enabled with a working backend. TTS plays through speakers after Read selected text aloud is enabled.

### Feedback

- **Sounds**: Pop on start, Glass on success, Basso on failure
- **Menu bar**: state icon for idle, recording, processing, done, error, and speaking
- **Overlay**: live duration and waveform while recording, progress/status while processing, copied or pasted result, error text, and speaking state

<p align="center">
  <img src="assets/macos-dictation-overlay.png" width="780" alt="Local Whisper recording overlay while dictating into notes">
</p>

---

## Transcription Engines

Switch via Settings, the menu bar, `lw engine <name>`, or config. Settings shows whether each managed model is downloaded, partial, or missing. Downloads stay inside the Transcription panel with progress and a cancel button; the dictation overlay is reserved for recording, transcription, speech, and result states.

| Engine | ID | Runs on | Languages |
|--------|----|---------|-----------|
| Parakeet-TDT v3 (default) | `parakeet_v3` | This Mac, in-process MLX | English and 24 European languages |
| Qwen3-ASR | `qwen3_asr` | This Mac, in-process MLX | Detects the language from the audio |
| Model library | `mlx` | This Mac, in-process MLX | Depends on the model, up to 99 |
| Apple SpeechTranscriber | `apple_speech` | This Mac, Apple SpeechAnalyzer | The locale you set |
| WhisperKit | `whisperkit` | This Mac, local server on port 50060 | 99 languages |
| Remote server | `remote` | The server you set up | Depends on the server's model |

Every engine card, the menu bar, and `lw models` say where the model runs: This Mac, Local network, or Internet. For Persian and other languages outside the European set, use Whisper large-v3 turbo from the Model library (in process), Qwen3-ASR, or WhisperKit.

Dictation keeps working on the current engine while another model downloads; the switch happens when the new model is loaded, and a failed switch restores the previous engine and setting. If the engine cannot start (model missing, load failed, server unreachable), the service stays up, shows the reason in the menu bar and Settings, and tries again on the next dictation.

Details: [Transcription engines](https://gabrimatic.github.io/local-whisper/product/engines/).

### Parakeet-TDT v3 (default)

The fast default for English and 24 European languages. In-process via [parakeet-mlx](https://github.com/senstella/parakeet-mlx). No server. The default checkpoint is NVIDIA Parakeet-TDT 0.6B v3, served through the `mlx-community/parakeet-tdt-0.6b-v3` MLX snapshot. Long audio is handled via overlapping chunks.

| Setting | Default | Notes |
|---------|---------|-------|
| `model` | `mlx-community/parakeet-tdt-0.6b-v3` | A Hugging Face repo id or a folder path. Downloaded by `setup.sh` |
| `timeout` | `0` | No limit |
| `chunk_duration` | `120.0` | Seconds per chunk for long audio. `0` disables chunking (pair with local attention). |
| `overlap_duration` | `15.0` | Overlap between consecutive chunks. |
| `decoding` | `"greedy"` | Or `"beam"` for a small quality bump at higher cost. |
| `beam_size` / `length_penalty` / `patience` / `duration_reward` | `5` / `0.013` / `3.5` / `0.67` | Beam-only tuning knobs. |
| `local_attention` | `false` | Reduces peak RAM for unchunked long audio. |

### Qwen3-ASR

In-process via [mlx-audio](https://github.com/Blaizzy/mlx-audio). No local server. Native long-audio support, up to 20 minutes in a single pass. Qwen3-ASR detects language from the audio. Switch with `lw engine qwen3_asr`; choose a size in Settings or `lw config`, or run `lw engine qwen3_asr 1.7b` / `lw engine qwen3_asr 0.6b`.

Local Whisper uses a community-maintained MLX conversion and runtime, not Qwen's official PyTorch stack. The default `mlx-community/Qwen3-ASR-1.7B-bf16` model provides higher quality. The `mlx-community/Qwen3-ASR-0.6B-bf16` option uses less memory and has lower latency, with a quality tradeoff. Both paths download once from Hugging Face and then run locally.

Both supported variants can use your enabled Vocabulary rules as Qwen3-ASR
context and hotwords. Local Whisper sends the full spoken-to-preferred mapping
only to engines and models that explicitly declare contextual-prompting
support; Parakeet-TDT, WhisperKit, and Apple SpeechTranscriber receive none of
it. The prompt is built in process, capped at 4,096 characters per request,
and never sent to a hosted service. Disable it with
`qwen3_asr.use_vocabulary = false`.

| Setting | Default | Notes |
|---------|---------|-------|
| `model` | `mlx-community/Qwen3-ASR-1.7B-bf16` | Higher-quality default. Select `mlx-community/Qwen3-ASR-0.6B-bf16` for lower memory and latency. |
| `use_vocabulary` | `true` | Use enabled Vocabulary rules as local Qwen context/hotwords, up to 4,096 characters. |
| `timeout` | `0` | No limit |
| `repetition_penalty` | `1.2` | Higher suppresses repetition loops |
| `repetition_context_size` | `100` | Tokens considered for repetition penalty |
| `chunk_duration` | `1200` | Seconds per internal chunk for long audio |
| `max_tokens` | `0` | `0` = auto-scale from duration. Cap for faster short-clip decode. |

### Model library

More on-device models through the MLX audio runtime (`mlx-audio`), loaded only when you select this engine. Switch with `lw engine mlx [model]`, or pick a model in Settings, which lists each one with its size.

| Model | ID | Languages | Download | Notes |
|-------|----|-----------|----------|-------|
| Cohere Transcribe 2.0 | `cohere-transcribe-2` | 14 languages, including English, German, French, Spanish, Arabic, Japanese and Chinese | about 2.4 GB | The most accurate here for English and German, and fast on long audio. `clean_mode` drops fillers. Apache 2.0. |
| Cohere Transcribe 2.0 Nano | `cohere-transcribe-2-nano` | The same 14 languages | about 0.55 GB | Small and very fast. `clean_mode` drops fillers. Apache 2.0. |
| Fluid Speech Pro | `fluid-speech-pro` (default) | English and 24 European languages | about 2.4 GB | Removes fillers and repeated words itself (`clean_mode`). CC-BY-4.0. |
| Whisper large-v3 turbo | `whisper-large-v3-turbo` | 99 languages, including Persian | about 1.5 GB | Accepts Vocabulary spellings as hints. MIT. |
| Nemotron Unified 0.6B | `nemotron-unified` | 25 European languages | about 0.7 GB | Smallest download in the library. OpenMDW-1.1. |

`mlx.model` also takes any Hugging Face repo id of an MLX speech-to-text model, or the path of a folder that holds one.

| Setting | Default | Notes |
|---------|---------|-------|
| `model` | `fluid-speech-pro` | A library ID, a Hugging Face repo id, or a folder path |
| `language` | `auto` | A language code (`en`, `de`, `fa`, ...) or `auto` |
| `clean_mode` | `true` | Fluid Speech Pro removes fillers and repeated words itself |
| `use_vocabulary` | `true` | Send enabled Vocabulary spellings to Whisper large-v3 turbo as an in-process hint |
| `timeout` | `0` | No limit |

### Apple SpeechTranscriber

Apple's SpeechAnalyzer API runs its SpeechTranscriber module on-device on supported macOS 26 and iOS 26 hardware. Local Whisper uses the final `transcription` preset for completed recordings, requires an explicit locale, and supports long audio without a Local Whisper chunk limit. Apple downloads, updates, shares, and eventually removes the language asset; Local Whisper tracks the real `AssetInventory` state and only releases its own reservation.

Switch with `lw engine apple_speech`. The current engine stays loaded until the selected language asset is ready.

| Setting | Default | Notes |
|---------|---------|-------|
| `locale` | `en-US` | Explicit BCP 47 locale. Automatic language detection is not available in SpeechTranscriber. |
| `timeout` | `0` | No limit. |

### WhisperKit

Whisper on Apple Neural Engine via [Argmax](https://github.com/argmaxinc/WhisperKit), served by `whisperkit-cli` on this Mac at `localhost:50060`. Install the CLI with `brew install whisperkit-cli`, then switch with `lw engine whisperkit`.

Local Whisper downloads the selected Core ML model into `~/.whisper/models` with the same progress, cancel, and resume as other models; a complete copy under `~/Documents/huggingface` is used as it is. WhisperKit runs on this Mac only. For a WhisperKit server on another machine, use the remote server engine.

| Model | Notes |
|-------|-------|
| `tiny` / `tiny.en` | Fastest, lowest accuracy |
| `base` / `base.en` | |
| `small` / `small.en` | |
| `large-v3-v20240930_626MB` | Best accuracy default, recommended by Argmax for maximum multilingual accuracy |
| `large-v3-v20240930_turbo_632MB` | Faster high-accuracy option |

### Remote server

Sends each finished recording to a speech-to-text model hosted somewhere else: a cloud service, a server on your network, or another app on this Mac. It uses the OpenAI-compatible `POST {base}/audio/transcriptions` API. It is never the default and never an automatic fallback, and the macOS app asks you to confirm before switching to a server that is not on this Mac, naming the host.

| Preset | Address | Suggested models |
|--------|---------|------------------|
| OpenAI | `https://api.openai.com/v1` | `gpt-transcribe` |
| Groq | `https://api.groq.com/openai/v1` | `whisper-large-v3-turbo`, `whisper-large-v3` |
| Mistral | `https://api.mistral.ai/v1` | `voxtral-mini-transcribe-3`, `voxtral-small-transcribe-3` |
| Your own server | Any server with that API | mlx-audio, vLLM, LocalAI, a WhisperKit server |

```bash
lw remote preset groq     # or: lw remote set <url> <model>
lw remote key             # saved in the macOS login Keychain (asks, hidden)
lw remote test            # check the connection and list models
lw remote use             # switch dictation to the remote server
```

- `https://` is required for internet hosts; `http://` works only for this Mac and private-network addresses. Redirects are refused and certificate checks cannot be turned off.
- The API key lives in the login Keychain, one entry per server. It is never written to `config.toml`, never logged, and never passed on a command line; a key saved for one server is not sent to another. `LOCAL_WHISPER_REMOTE_API_KEY` is read only when the Keychain has no key for that server.
- Long recordings are split at a quiet moment to respect `max_upload_mb` (24) and `max_chunk_seconds` (600). Rate limits and server errors are retried with backoff, and errors say what happened.
- `language` and Vocabulary spellings (`use_vocabulary`) go to the server as hints, plus an optional `prompt`.

Details: [Remote server](https://gabrimatic.github.io/local-whisper/product/engines/#remote-server).

---

## Text-to-Speech

Three voice models, all in-process after install. No local server. Playback starts before the whole text is synthesized.

| Voice model | `[tts] provider` | Voices | Download | Notes |
| --- | --- | --- | --- | --- |
| Kokoro-82M | `kokoro` (default) | 50+ voices in 9 languages | about 360 MB | Adjustable speed. Needs spaCy `en_core_web_sm` and `espeak-ng`. |
| Phonon 31M (Gradium) | `phonon` | 42 English voices (American, British, characters) | about 110 MB | Starts speaking at once and uses the least memory. Fixed speed. Apache 2.0. Runs on Gradium's `ptts` runtime. |
| Ming-3.0 TTS 0.5B (inclusionAI) | `ming` | 5 English voices (American, British) | about 3 GB | The most natural voice. Fixed speed. MIT. Runs on mlx-audio. |

Pick the voice model and voice in Settings -> Voice or with `lw config`. A new voice model downloads and loads right away, with progress. `lw whisper --voices` lists the voices of the model in use.

Toggle from the menu bar or Settings -> Voice. Turning it on downloads the voice model in use. Run `./setup.sh` while the toggle is on to pre-fetch the assets before the first speak. If the voice is missing when the service starts with text-to-speech on, it downloads then; until it is on disk, the shortcut shows "Voice not ready".

Use it from the keyboard or CLI:

- **⌥T** on selected text in any app. Press ⌥T again, Esc, or start a recording to stop.
- **CLI:** `lw whisper "text"`, `lw whisper --voice af_bella "text"`, or pipe stdin with `echo "hello" | lw whisper`.

The overlay shows "Generating speech..." during synthesis, then "Speaking..." during playback. The shortcut is configurable via `tts.speak_shortcut` in config.

### Speed

`[kokoro_tts] speed` sets the speaking rate for the shortcut and the CLI: `1.0` is the voice's natural pace, `0.5` half speed, `2.0` double. A value outside 0.5 to 2.0 falls back to `1.0` with a warning. Override it per call:

```bash
lw whisper --speed 1.2 "text"
```

### Write to a file

`--output` renders the speech without playing it, so another program can play it through its own audio engine:

```bash
lw whisper --voice af_heart --speed 1.1 --output reply.wav "text"
lw whisper --output - "text" > reply.wav   # - writes the WAV to stdout
```

The WAV is 24 kHz (Kokoro's native rate), mono, 16-bit signed PCM. The file is written whole or not at all, and an existing file is replaced. `--output -` refuses to write to a terminal.

Every failed `lw whisper` exits non-zero with one line on stderr: service not running, text-to-speech off, voice not downloaded, unknown voice, speed out of range, text with no words, or an output path that cannot be written. Ctrl+C exits 130 and writes nothing.

### Voices

The default is Heart (`af_heart`), the only voice Kokoro grades A: warm, natural American English. List every voice on this Mac with `lw whisper --voices`.

The most natural English voices, by Kokoro's own grade:

| Voice | ID | Type | Grade |
|-------|-----|------|-------|
| Heart | `af_heart` (default) | American female | A |
| Bella | `af_bella` | American female | A- |
| Nicole | `af_nicole` | American female | B- |
| Emma | `bf_emma` | British female | B- |
| Michael | `am_michael` | American male | C+ |
| Fenrir | `am_fenrir` | American male | C+ |
| George | `bm_george` | British male | C |

Kokoro also ships Spanish, French, Hindi, Italian, and Brazilian Portuguese voices, which `lw whisper --voices` lists. Japanese and Mandarin voices need text packages this install does not include.

---

## Grammar Backends

Grammar cleanup is optional. Pick a backend or keep transcription-only mode:

| Backend | Requirements | Notes |
|---------|-------------|-------|
| **Apple Intelligence** | macOS 26+, Apple Silicon, Apple Intelligence enabled | On-device Foundation Models |
| **Ollama** | [Ollama](https://ollama.com) installed and running | Works on any Mac |
| **LM Studio** | [LM Studio](https://lmstudio.ai) with a model loaded and the local server started | Works on any Mac |
| **Disabled** | None | Transcription only |

Switch from the menu bar, Settings, or `lw backend <name>`. The menu bar switch is instant; the CLI switch restarts the service.

Ollama and LM Studio run on this Mac by default. To use a server on another machine, change its `url` and `check_url`: `http://` works for private-network addresses, and an internet host needs `https://`. Redirects are refused. Turning grammar on before the server is running keeps it on and connects when the server answers. If a grammar request fails, you get the raw transcription, the error carries the real HTTP status, and with notifications on, a "Grammar skipped" notification appears.

<details>
<summary><strong>Ollama setup</strong></summary>

1. Download from [ollama.com](https://ollama.com)
2. Pull a model and start the server:

```bash
ollama pull gemma3:4b-it-qat
ollama serve
```

</details>

<details>
<summary><strong>LM Studio setup</strong></summary>

1. Download from [lmstudio.ai](https://lmstudio.ai)
2. Download and load a model (e.g., `google/gemma-3-4b`)
3. **Start the local server**: Developer tab > Start Server

Note: Loading a model does **not** start the server. Start it from Developer tab.

</details>

---

## Usage

### CLI

`lw` controls the service and local utilities:

```bash
lw                  # Status and help
lw status           # Service status, PID, grammar backend
lw start            # Open Local Whisper
lw stop             # Quit it
lw restart          # Quit and open it again (source installs rebuild it when needed)
lw build            # Rebuild Swift UI app

lw engine           # Show current engine and list available
lw engine whisperkit  # Switch transcription engine
lw engine mlx whisper-large-v3-turbo  # Model library, choose a model
lw backend          # Show current grammar backend and list available
lw backend ollama   # Switch grammar backend

lw models           # Every model: state, size, and location
lw models download fluid-speech-pro
lw models remove qwen3_asr

lw remote           # Show the remote server settings
lw remote set <url> <model>
lw remote preset openai|groq|mistral
lw remote url|model|language <value>
lw remote key       # Save the API key in the Keychain (asks, hidden)
lw remote key --clear
lw remote test      # Check the connection and list models
lw remote use       # Switch dictation to the remote server

lw replace          # Show text replacement rules
lw replace add "gonna" "going to"
lw replace remove "gonna"
lw replace on|off   # Enable or disable replacements
lw replace import rules.csv   # Bulk-import rules (CSV, TSV, "a"="b", or a -> b)
lw replace export rules.csv   # Write current rules to a file
lw replace test "gonna say this"  # Preview what the current rules produce

lw whisper "text"   # Speak text aloud via Kokoro TTS
lw whisper --voice af_bella --speed 1.2 "text"
lw whisper --output reply.wav "text"   # Write a WAV (24 kHz mono 16-bit) instead of playing
lw whisper --voices # List the voices on this Mac
echo "hello" | lw whisper

lw listen           # Record until Ctrl+C (10 minute cap), output transcription
lw listen 30        # Record up to 30 seconds
lw listen --raw     # Raw transcription, no grammar

lw transcribe recording.wav
lw transcribe --raw audio.wav

lw stats            # Show usage statistics computed from history
lw export           # Export history to ~/Desktop/local-whisper-history.md
lw export --format json --out ~/Downloads/history.json
lw export --format txt --limit 50

lw config           # Interactive config editor (static summary when piped)
lw config edit      # Open config.toml in $EDITOR
lw config path      # Print config file path
lw doctor           # Check system health
lw doctor --fix     # Auto-repair issues
lw doctor --report  # Write a shareable report (transcript log lines redacted)
lw setup            # Finish first-time setup after Homebrew install
lw log              # Tail service log
lw update           # Pull, install the locked deps, warm up models, rebuild, restart
lw version          # Show version
lw uninstall        # Remove Local Whisper
```

### Dictation Commands

Speak these phrases anywhere in a dictation and Local Whisper replaces them with the literal punctuation or whitespace:

| Spoken | Inserted |
|--------|----------|
| "new line" | newline |
| "new paragraph" | blank line |
| "period" | . |
| "comma" | , |
| "question mark" | ? |
| "exclamation mark" | ! |
| "colon" | : |
| "semicolon" | ; |
| "dash" | ` - ` (space, hyphen, space) |
| "open paren" / "close paren" | ( / ) |
| "open quote" / "close quote" | " |
| "hyphen" | - |
| "ellipsis" | ... |
| "scratch that" | deletes the current sentence fragment |

The default set also accepts "full stop" for a period, "exclamation point" for an exclamation mark, "new section" for a blank line, and "strike that" for "scratch that".

Custom commands go under `[dictation.commands]` in `~/.whisper/config.toml`. The pass runs before grammar correction, so grammar sees well-punctuated sentences.

The same deterministic pass also drops speech fillers from live dictation and `lw listen`. "uh", "umm", "hmm", and "mm-hmm" are always removed. "um", "er", "ah", and "oh" are removed only when pauses set them off and the text reads as English, so German "Er kommt um 5 Uhr" stays intact. Nothing next to a number is touched ("5 mm"), and phrases such as "uh oh" and "oh no" stay. When a removed filler opened a sentence, the next word takes its capital letter ("Um, turn it down" becomes "Turn it down"). This does not require grammar correction or any AI backend.

### Menu Bar Controls

The menu bar does not drive normal dictation. The global hotkey does. Use the menu bar for state and controls:

| Item | What it does |
|------|-------------|
| Status | Live state: waveform and timer while recording, transcription progress, download progress with Cancel, "Switching to ...", an engine problem with Download or Try again, latched errors, or Ready. A Start button appears when the service is down |
| Quick toggles | Paste at cursor, replacements, read aloud, and sounds |
| Engine | Switch transcription engine in place; the picker changes once the service confirms. Entries say Not set up, Internet (host), or Download with the size |
| Grammar | Switch grammar backend in place, including Off |
| Recent | Latest transcriptions, click to copy, hover to reveal the audio in Finder |
| Footer | Settings, retry last transcription, a More menu, and quit |
| More | Copy last transcription, transcripts / audio / log folders, check for updates, restart the service, and replay the tutorial |

The menu bar icon follows your voice while you record, folds to dots when the service is not running, and shows an exclamation mark when the speech engine has a problem. While a recording is sent to a remote server, the panel shows "Sending audio to host".

### Settings

Sidebar layout with focused panels:

<p align="center">
  <img src="assets/macos-settings-recording.png" width="760" alt="Local Whisper macOS settings">
</p>

| Panel | Covers |
|-------|--------|
| Recording | Trigger key, double-tap window, audio cleanup, duration limits |
| Transcription | One card per engine: state, where it runs (This Mac, Local network, Internet), size, folder, and downloads with progress, Cancel, and Resume download. Model library and remote server settings, plus per-engine parameters |
| Grammar | Master toggle, backend picker, per-backend connection and limits |
| Vocabulary | Searchable replacement editor with import / export |
| Voice | Text-to-speech voice and shortcut with the Kokoro voice download, dictation command editor, filler toggle |
| Shortcuts | Proofread / rewrite / prompt-engineer keybindings, full cheatsheet |
| Output | Overlay, sounds, notifications (permission asked only when turned on), paste-at-cursor, history limit |
| Activity | Sessions, words, 30-day chart, top words, top replacement triggers |
| Advanced | Live status, permission state per row, storage paths, speech model storage with used and free space, model idle unload, service log, Run lw doctor (opens Terminal), service restart |
| About | Version, credits, replay tutorial |

Settings save to `~/.whisper/config.toml` and apply immediately, including the trigger key and the transform and speak shortcuts. Restarting the service from the app keeps the Settings window open. Details: [macOS app](https://gabrimatic.github.io/local-whisper/product/macos/).

---

## Configuration

Settings are stored in `~/.whisper/config.toml`. Edit them from the app, with `lw config`, or directly.

Common fields:

| Section | What to change |
|---------|----------------|
| `[hotkey]` | Trigger key and double-tap timing |
| `[transcription]` | Active engine: `parakeet_v3`, `qwen3_asr`, `mlx`, `apple_speech`, `whisperkit`, or `remote` |
| `[mlx]` | Model library model, language, and clean mode |
| `[remote]` | Remote server address, model, language, hints, and upload limits (the API key lives in the Keychain) |
| `[grammar]` | Grammar backend and enable/disable state |
| `[audio]` | VAD, noise reduction, normalization, pre-buffer, and duration limits |
| `[service]` | Idle model unload timing for memory versus next-dictation latency |
| `[ui]` | Overlay, sounds, notifications, and auto-paste |
| `[tts]` | Text-to-speech toggle and shortcut |
| `[kokoro_tts]` | Voice and speaking speed |

See [Configuration reference](https://gabrimatic.github.io/local-whisper/reference/configuration/) for the full TOML reference.

---

## Privacy

By default, everything stays on your Mac or on servers you run. Audio leaves the Mac only when you set up the remote engine with a server that is not on the Mac and select it. There is no telemetry, no account, and no automatic fallback to any server. Setup, model downloads, `lw update`, and `lw doctor --fix` use the network to install packages, fetch models, or update the checkout.

| Component | Runs at |
|-----------|---------|
| Parakeet-TDT v3 | In-process MLX |
| Qwen3-ASR | In-process MLX |
| Model library | In-process MLX |
| Apple SpeechTranscriber | On-device SpeechAnalyzer |
| Kokoro TTS | In-process MLX |
| WhisperKit | localhost:50060, this Mac only |
| Remote server | The server you set up; off unless you select it |
| Apple Intelligence | On-device |
| Ollama | localhost:11434 by default; another machine at an address you set |
| LM Studio | localhost:1234 by default; another machine at an address you set |

The mobile apps follow the same rule: packs and history stay on the phone and out of backups, and audio leaves the phone only through a remote server you set up.

Models cache at `~/.whisper/models/`, or load from a folder you point a model setting at. Config, history, and backups live under `~/.whisper/`. Remote server API keys live in the macOS login Keychain.

While the remote engine is selected, its server receives each recording, the model name, the language, the optional prompt, and Vocabulary spellings when `remote.use_vocabulary` is on. Ollama or LM Studio at an address on another machine receives the transcript text. Details: [Privacy and security](https://gabrimatic.github.io/local-whisper/reference/security/).

---

## Architecture

Local Whisper is one Mac app with a voice engine inside. The Swift app owns the UI, the macOS permissions, and the login item. It runs the Python engine as its child, so macOS shows Local Whisper for everything the engine does.

```
Python engine (child of the app, "Local Whisper Engine")
  ├── Recording, transcription, grammar, replacements, clipboard, hotkeys
  ├── Text-to-Speech (Kokoro-82M, in-process)
  ├── Model downloader (size check, progress, cancel, resume, checksums)
  ├── IPC server at ~/.whisper/ipc.sock (Swift UI communication)
  ├── Command server at ~/.whisper/cmd.sock (CLI commands)
  ├── Pipeline watchdog (per-stage timeouts, skip-don't-freeze)
  └── Crash recovery (~/.whisper/processing.marker + current_session.jsonl)

Local Whisper.app (Swift, in Applications)
  ├── Starts, watches, and stops the engine; opens at login
  ├── Microphone and Accessibility permission
  ├── Menu bar with grammar submenus and transcription history
  ├── Floating overlay pill (recording, processing, speaking states)
  ├── NSWorkspace sleep/wake observer → resync_audio IPC
  └── Settings window (lists Ollama / LM Studio models when local servers are reachable)
```

The app starts the engine again after a crash, up to four times in two minutes, and leaves it alone after a clean stop. The app is signed with one certificate for every release, so its permissions survive updates. If the speech engine cannot start or Microphone permission is missing, the service keeps running and shows the reason instead of exiting.

Recordings longer than five minutes use the chunked pipeline. Each VAD segment is transcribed, grammar-corrected, and persisted to `~/.whisper/current_session.jsonl` before the next chunk runs, so a crash mid-lecture recovers completed chunks on next boot. A part that fails to transcribe is marked in the text, and the result shows "Copied with gaps" or "Pasted with gaps". Crash recovery replays an interrupted recording once, so audio that crashes the engine cannot crash every restart.

<details>
<summary><strong>Data flow</strong></summary>

```
┌───────────────────────────────────────────────────────────┐
│  Microphone → pre-buffer (ring) + live capture            │
└──────────────────────────┬────────────────────────────────┘
                           ▼
┌───────────────────────────────────────────────────────────┐
│  Audio Processing                                         │
│  VAD → silence trim → noise reduction → normalize         │
└──────────────────────────┬────────────────────────────────┘
                           ▼
┌───────────────────────────────────────────────────────────┐
│  Transcription Engine                                     │
│                                                           │
│  Parakeet-TDT v3 │  Qwen3-ASR        │  Model library     │
│  MLX, default    │  MLX              │  MLX               │
│                                                           │
│  Apple Speech    │  WhisperKit       │  Remote server     │
│  SpeechAnalyzer  │  Server, this Mac │  Opt-in, your host │
└──────────────────────────┬────────────────────────────────┘
                           ▼
┌───────────────────────────────────────────────────────────┐
│  Grammar Correction                                       │
│                                                           │
│  Apple Intelligence │  Ollama          │  LM Studio       │
│  On-device          │  Mac by default  │  Mac by default  │
│                     │  or your address │  or your address │
└──────────────────────────┬────────────────────────────────┘
                           ▼
┌───────────────────────────────────────────────────────────┐
│  Text Replacements                                        │
│  Case-insensitive, word-boundary-aware regex              │
└──────────────────────────┬────────────────────────────────┘
                           ▼
┌───────────────────────────────────────────────────────────┐
│  Clipboard or cursor paste · Saved to ~/.whisper/         │
│  (hold-to-record pastes; auto_paste pastes all dictation) │
└───────────────────────────────────────────────────────────┘
```

</details>

---

## Troubleshooting

<details>
<summary><strong>The trigger key does nothing, or macOS does not ask for a permission</strong></summary>

Click the Local Whisper icon in the menu bar. If a permission is missing, it says which one and has an **Allow** button. The button always brings up the macOS prompt, also after an earlier No and when the switch in System Settings is on but no longer counts. Dictation starts working the moment you allow it.

Entries called `Python`, `python3.12`, `local-whisper`, or `wh` in Privacy & Security come from versions before 1.16. Local Whisper no longer uses them, and you can remove them.

</details>

<details>
<summary><strong>Double-tap not working</strong></summary>

Tap twice within 0.4s (default). Adjust `double_tap_threshold` in config when you want a wider or tighter window.

</details>

<details>
<summary><strong>Apple Intelligence not working</strong></summary>

Verify:
1. **macOS 26** or later
2. **Apple Silicon** (M1/M2/M3/M4)
3. **Apple Intelligence** enabled in System Settings > Apple Intelligence & Siri

</details>

<details>
<summary><strong>Ollama not working</strong></summary>

Verify:
1. Ollama installed: [ollama.com](https://ollama.com)
2. Model pulled: `ollama pull gemma3:4b-it-qat`
3. Server running: `ollama serve`

</details>

<details>
<summary><strong>LM Studio not working</strong></summary>

Verify:
1. LM Studio installed: [lmstudio.ai](https://lmstudio.ai)
2. A model is downloaded and loaded
3. **Local server is running** (most common issue): Developer tab > Start Server
4. Confirm with: `curl http://localhost:1234/v1/models`

Loading a model does **not** start the server.

</details>

<details>
<summary><strong>Slow first transcription</strong></summary>

`setup.sh` downloads the active transcription model, and the service warms it when it starts. Fresh installs use Parakeet by default. Qwen3-ASR, Model library, and WhisperKit models download when you switch to them, macOS manages Apple SpeechTranscriber language assets, and Kokoro downloads only after text-to-speech is enabled. Settings verifies each runtime's real ready state before switching.

If idle model unload is enabled, Local Whisper can release the model from RAM while the service stays ready. The next transcription reloads the model on demand. Setup, update, and restart checks wait for the service command socket, not for the model to remain resident in memory.

</details>

<details>
<summary><strong>Model download failed or stopped</strong></summary>

Press Download again or run `lw models download <name>`. The download continues from the last byte. The error says why it stopped: no internet, model not found, needs an approved Hugging Face account, or not enough disk space (Local Whisper keeps 1 GB free beyond the model). `lw models` shows every model with its state, size, and location. If a downloaded model no longer loads, press Retry on its card in Settings or run `lw models download <name>`: both check its files and fetch the missing or damaged ones again.

</details>

<details>
<summary><strong>Remote server not working</strong></summary>

Run `lw remote test`. It checks the address, the API key, and, when the server lists them, the model name. Internet hosts need `https://`, redirects are refused, and keys are saved per server address, so a key saved for one server does not apply to another. Details: [Troubleshooting](https://gabrimatic.github.io/local-whisper/troubleshooting/).

</details>

<details>
<summary><strong>Paste failed</strong></summary>

The overlay shows "Paste failed. Text copied." and the text stays on the clipboard. Paste it with Cmd+V.

</details>

<details>
<summary><strong>Empty transcription</strong></summary>

- Speak clearly, close to the microphone
- Check microphone permissions in System Settings or use Settings -> Advanced -> Permissions to request them again
- Confirm the correct input device is selected. If macOS routes input to a virtual device such as BlackHole, select a real microphone in System Settings -> Sound -> Input.
- If the first recording after sleep, wake, or a long idle period is empty, try once more. Local Whisper backs off, refreshes the CoreAudio device list, and resets stale macOS input streams when it sees all-zero audio or a PortAudio input error.

</details>

<details>
<summary><strong>Overlay not showing</strong></summary>

Check `show_overlay = true` in `~/.whisper/config.toml`.

</details>

---

## Development

```bash
uv sync --locked --python 3.12   # locked dependencies in .venv; Python 3.11 or 3.12
source .venv/bin/activate

lw build              # Build Local Whisper.app
lw start              # Put it into Applications and open it
pytest tests/         # Run the full test suite
```

### Mobile Apps

The Flutter app lives in `src/flutter/local_whisper`.

| Surface | Status | Notes |
|---------|--------|-------|
| Flutter iOS app + keyboard | Native transcription wired and simulator-checked | Uses `AVAudioEngine` plus WhisperKit/Core ML or the shared Apple SpeechAnalyzer core. Not yet verified on a physical device. |
| Flutter Android app + keyboard | Native transcription wired and emulator-checked | Uses local WAV recording plus sherpa-onnx. Parakeet-TDT 0.6B is the recommended Android pack, with Qwen3-ASR 0.6B for broader language coverage. Not yet verified on a physical device. |

See [Mobile apps](https://gabrimatic.github.io/local-whisper/product/mobile/) for setup flow, keyboard behavior, model packs, the remote server on the phone, Android notes, and mobile checks.

### Adding an Engine or Grammar Backend

Engines: implement `TranscriptionEngine` in `engines/`, register in `ENGINE_REGISTRY`. Engines that download weights add a `ModelSpec` in `engines/status.py`; the shared downloader in `engines/model_store.py` fetches them.
Grammar backends: implement `GrammarBackend` in `backends/`, register in `BACKEND_REGISTRY`.

Menu, CLI, and Settings entries come from the registries.

<details>
<summary><strong>Project structure</strong></summary>

```
local-whisper/
├── pyproject.toml
├── setup.sh
├── tests/
│   ├── test_flow.py
│   └── fixtures/
├── LocalWhisperUI/                  # Swift UI app + Apple Speech helper
│   ├── Package.swift
│   ├── Sources/AppleSpeechCore/     # Shared macOS/iOS SpeechAnalyzer core
│   ├── Sources/LocalWhisperSpeech/  # Apple SpeechTranscriber helper executable
│   └── Sources/LocalWhisperUI/
│       ├── AppMain.swift            # @main entry point
│       ├── AppState.swift           # Observable state, IPC handler, ConnectionState
│       ├── IPCClient.swift          # Unix socket client + connection-state publishing
│       ├── IPCMessages.swift        # Codable message types
│       ├── Theme.swift              # Colors, type, spacing, radii, tones, motion
│       ├── Controls.swift           # Buttons, switch, slider, stepper, fields, progress
│       ├── Components.swift         # Panel scaffold, cards, rows, choice cards, toggles
│       ├── VoiceView.swift          # The live voice: pill, menu, menu bar icon
│       ├── TriggerDemo.swift        # The trigger key showing how it works
│       ├── MenuBarView.swift        # Menu bar dropdown (status + connection state)
│       ├── OverlayWindowController.swift
│       ├── OverlayView.swift        # Floating pill: voice + state
│       ├── OnboardingView.swift     # First-launch + replay tutorial
│       ├── SettingsView.swift       # Sidebar root + section enum
│       ├── RecordingPanel.swift     # Trigger key + audio cleanup
│       ├── TranscriptionPanel.swift # Engine picker + per-engine params
│       ├── EngineSettingsSections.swift # Per-engine settings sections
│       ├── RemoteSection.swift      # Remote server address, model, key, test
│       ├── EngineGate.swift         # Confirm before a remote switch or large download
│       ├── GrammarPanel.swift       # Backend picker + Ollama / LM Studio / AI
│       ├── VoicePanel.swift         # TTS + dictation commands
│       ├── VocabularyPanel.swift    # Replacements editor (search, import / export)
│       ├── OutputPanel.swift        # Overlay, sounds, notifications, paste, history
│       ├── ShortcutsPanel.swift     # Text-transform keybindings + cheatsheet
│       ├── ActivityPanel.swift      # Usage stats with 30-day chart
│       ├── AdvancedPanel.swift      # Live status, storage, diagnostics, service control
│       ├── AboutView.swift          # Hero, credits, links, replay tutorial
│       ├── SharedViews.swift        # DeferredText fields, StatusPill, InlineNotice, headers
│       ├── Snapshots.swift          # --snapshot: render every screen to PNG
│       └── Constants.swift
├── src/flutter/local_whisper/        # Flutter iOS and Android app
│   ├── lib/
│   │   ├── main.dart
│   │   └── src/
│   │       ├── app.dart              # Tabs, record/history/modes/models/settings UI
│   │       ├── app_remote.dart       # Remote server settings page
│   │       ├── remote_engine.dart    # Remote server engine (address rules, key, requests)
│   │       ├── native_speech_service.dart
│   │       ├── sherpa_speech_service.dart # Android sherpa-onnx transcription
│   │       ├── model_store.dart      # Pack catalog, download, resume, checksums
│   │       ├── text_polisher.dart    # Local cleanup and modes
│   │       ├── history_store.dart    # Local persistence
│   │       └── models.dart
│   ├── ios/Runner/
│   │   ├── LocalSpeechBridge.swift   # AVAudioEngine + WhisperKit/Apple Speech bridge
│   │   ├── LocalSetupBridge.swift    # Keychain keys, backup exclusion, local-only copy
│   │   ├── AppDelegate.swift
│   │   └── SceneDelegate.swift
│   ├── ios/LocalWhisperKeyboard/     # Native keyboard extension
│   ├── android/app/src/main/
│   │   ├── AndroidManifest.xml       # App identity, microphone, network, haptics, input method
│   │   ├── kotlin/info/gabrimatic/localwhisper/
│   │   │   ├── MainActivity.kt       # Method/event channels for recording and setup
│   │   │   └── LocalWhisperInputMethodService.kt
│   │   └── res/                      # Launch theme, keyboard XML, launcher icons
│   └── test/
└── src/whisper_voice/
    ├── app.py              # App class + service_main (imports mixins)
    ├── app_ipc.py          # IPCMixin: IPC send/receive
    ├── app_recording.py    # RecordingMixin: keyboard + recording lifecycle
    ├── app_pipeline.py     # PipelineMixin: transcription pipeline
    ├── app_commands.py     # CommandsMixin: CLI command handlers
    ├── app_switching.py    # SwitchingMixin: engine/backend switching
    ├── cli/                # CLI package (lw)
    │   ├── constants.py    # Colors, path constants
    │   ├── lifecycle.py    # start/stop/status
    │   ├── build.py        # Swift UI build, restart
    │   ├── settings.py     # engine/backend/replace commands
    │   ├── editor.py       # Interactive config TUI
    │   ├── client.py       # whisper/listen/transcribe socket client
    │   ├── doctor.py       # lw doctor + lw update
    │   ├── doctor_report.py # Redacted diagnostic report writer
    │   ├── models.py       # lw models: list, download, remove
    │   ├── remote.py       # lw remote: server, key, test, use
    │   ├── history.py      # lw stats + lw export
    │   └── main.py         # help, version, cli_main dispatcher
    ├── config/             # Config package
    │   ├── schema.py       # Dataclasses + DEFAULT_CONFIG
    │   ├── loader.py       # load_config, get_config, singleton
    │   ├── toml_helpers.py # _find/_replace_in_section, _serialize_toml_value
    │   └── mutations.py    # add/remove_replacement, update_config_field
    ├── ipc_server.py       # IPC server (Swift UI)
    ├── cmd_server.py       # Command server (CLI)
    ├── audio.py            # Recording and pre-buffer
    ├── audio_processor.py  # VAD, noise reduction, normalization
    ├── backup.py           # History persistence
    ├── grammar.py          # Grammar backend factory
    ├── transcriber.py      # Engine routing
    ├── utils.py            # Helpers
    ├── shortcuts.py        # Text transformation shortcuts
    ├── replacements.py     # Replacement rule engine
    ├── dictation_commands.py # Spoken punctuation and filler stripping
    ├── stats.py            # Usage statistics
    ├── history_export.py   # History export formats
    ├── recovery.py         # Crash recovery markers
    ├── long_session.py     # Chunked long-session pipeline
    ├── watchdog.py         # Per-stage pipeline timeouts
    ├── key_interceptor.py  # CGEvent tap
    ├── tts_processor.py    # TTS shortcut handler
    ├── tts/
    │   ├── base.py         # TTSProvider base
    │   ├── kokoro_tts.py   # Kokoro provider (MLX)
    │   └── voices.py       # Voice names, labels, and checks
    ├── engines/
    │   ├── base.py             # TranscriptionEngine base + capabilities
    │   ├── parakeet.py         # Parakeet-TDT v3 (MLX, default)
    │   ├── qwen3_asr.py        # Qwen3-ASR (MLX)
    │   ├── qwen3_models.py     # Validated Qwen3-ASR model catalog
    │   ├── mlx_engine.py       # Model library (MLX audio runtime)
    │   ├── mlx_catalog.py      # Model library catalog
    │   ├── apple_speech.py     # Apple SpeechTranscriber (on-device, macOS 26+)
    │   ├── whisperkit.py       # WhisperKit (server on this Mac)
    │   ├── whisperkit_runtime.py # whisperkit-cli discovery and install
    │   ├── remote.py           # Remote server (opt-in, OpenAI-compatible API)
    │   ├── remote_support.py   # Address rules, location labels, Keychain key
    │   ├── context.py          # Bounded local vocabulary context builder
    │   ├── status.py           # Where each model is, its size, where it runs
    │   ├── model_store.py      # One downloader: size check, resume, checksums
    │   └── download_progress.py # Download progress IPC (bytes, speed, time left)
    └── backends/
        ├── base.py         # Backend base
        ├── modes.py        # Transformation modes
        ├── ollama/
        ├── lm_studio/
        └── apple_intelligence/
```

Data stored in `~/.whisper/`:
```
~/.whisper/
├── config.toml             # Settings
├── ipc.sock                # Python/Swift IPC
├── cmd.sock                # CLI commands
├── runtime                 # Which install the app runs its engine from
├── last_recording.wav
├── last_raw.txt            # Before grammar
├── last_transcription.txt  # Final text
├── audio_history/
├── history/                # Last 100 transcriptions
└── models/                 # Every downloaded model (Hugging Face cache layout)
```

</details>

---

## Credits

[parakeet-mlx](https://github.com/senstella/parakeet-mlx) (MLX port of NVIDIA Parakeet) · [mlx-audio](https://github.com/Blaizzy/mlx-audio) · [Fluid Speech Pro](https://huggingface.co/FluidVoice-Labs/fluid-speech-pro-mlx) by FluidVoice · [Whisper](https://github.com/openai/whisper) by OpenAI · [Nemotron](https://huggingface.co/nvidia) by NVIDIA · [Parakeet-TDT](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) by [NVIDIA NeMo](https://github.com/NVIDIA/NeMo) · [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR) by [Qwen Team](https://qwen.ai) · [Kokoro-82M](https://github.com/remsky/Kokoro-FastAPI) · [WhisperKit](https://github.com/argmaxinc/WhisperKit) by [Argmax](https://www.argmaxinc.com) · [Apple Intelligence](https://www.apple.com/apple-intelligence/) · [Apple FM SDK](https://github.com/apple/python-apple-fm-sdk) · [Ollama](https://ollama.com) · [LM Studio](https://lmstudio.ai) · [SwiftUI](https://developer.apple.com/swiftui/)

Fluid Speech Pro by FluidVoice. Built on NVIDIA Parakeet TDT 0.6B v3 and Moondream Parakeet Ultra.

Libraries, speech models, and the typeface belong to their authors and keep their own licenses. All of them, with trademarks, are in [THIRD_PARTY.md](THIRD_PARTY.md).

## License

**Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.** Local Whisper is made and owned by one person, and the source is public so you can see what it does with your voice. It is not open source.

Under the [PolyForm Strict License 1.0.0](LICENSE) you may install it from here and use it for noncommercial purposes. You may not copy it into anything, change it, share it, host it, or sell it. Commercial use needs my written permission.

When you show, review, or write about it, name it and its author: *Local Whisper by Soroush Yousefpour, https://github.com/gabrimatic/local-whisper*.

[NOTICE.md](NOTICE.md) has this in full: what is allowed, official sources, credit, name and icon.

I do not take contributions. Pull requests are closed, and bug reports are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

---

[Soroush Yousefpour](https://gabrimatic.info)

<a href="https://www.buymeacoffee.com/gabrimatic"><img src="https://cdn.buymeacoffee.com/buttons/default-orange.png" alt="Buy me a coffee" width="170" height="39"></a>
