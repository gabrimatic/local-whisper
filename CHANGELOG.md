# Changelog

This changelog tracks notable Local Whisper changes.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [1.16.0] - 2026-12-23

### Changed

- New logo: your voice on both sides, and in the middle the text cursor it becomes. It is one drawing everywhere now: the app, the menu bar, macOS permission prompts and lists, the phone apps, the documentation, and this repository.
- The menu bar icon is the logo. Its bars spread from the cursor while you speak, and the cursor turns into the check or the exclamation mark in place.
- Local Whisper is one app in Applications now. It asks for Microphone and Accessibility itself, under its own name and icon, and opens at login as Local Whisper. Before, macOS listed the parts as Python, python3.12, local-whisper, or wh. After this update macOS asks once more for both permissions; the old entries in System Settings can be deleted.
- Every release is signed with the same certificate, so updates keep the permissions you gave. Before, an update of Python could cancel them without a word.
- The command is `lw`. `wh` still works.
- Opening Local Whisper from Applications or Spotlight while it runs shows Settings.
- `lw uninstall` also removes the app, its login item, and its permissions.
- New license: the [PolyForm Strict License 1.0.0](LICENSE). You may install Local Whisper from its official sources and use it for noncommercial purposes. Copying, changing, and sharing it are no longer allowed. [NOTICE.md](NOTICE.md) says it in plain words, with how to credit it. Earlier versions keep the license they were published with.
- Contributions are closed. Bug reports are welcome.
- [THIRD_PARTY.md](THIRD_PARTY.md) lists the libraries, speech models, and typeface that belong to others.

### Fixed

- After an update from a version before 1.16, macOS could go on showing the old menu app's icon and name. Local Whisper now takes the old copies out of the list macOS keeps.
- The Apple speech helper is called Local Whisper Speech in Activity Monitor, like the other parts of the app.
- A missing permission no longer looks like a broken app: the menu bar icon and the menu say which one is missing, and Allow always brings up the macOS prompt, also after an earlier No or when the switch in System Settings is on but no longer counts. Dictation works the moment it is allowed, without a restart.
- Pasting, replacing a selection, and reading a selection in Chrome and similar apps went through System Events, which needs a third permission macOS did not always ask for. They now need only Accessibility.
- `lw doctor` checks the permissions of Local Whisper, not of the terminal it runs in.
- Updating, or having both a Homebrew and a source install, could leave two login entries that started two services against each other. The app removes them.
- The app starts its voice engine again when the engine crashes.

### Security

- The app is signed with the hardened runtime, and its engine starts with a clean environment and refuses a plain start from outside the app. This makes misuse harder, not impossible: the engine still loads Python and its libraries from the Homebrew or source install, so a malicious program already running under your account could use the permissions you gave Local Whisper.

## [1.15.0] - 2026-12-23

### Changed

- The macOS app has a new design: ink and ice colors with one blue accent, set in IBM Plex Sans, in dark and light. Every feature, setting, shortcut and default is where it was.
- The recording pill is one continuous drawing. A text cursor opens into your live voice, the bars fold into words while they are transcribed, and the cursor turns into a check when the text lands, or an exclamation mark with the reason when something went wrong. It grows and shrinks with what it has to say.
- The menu bar icon is the same drawing: it follows your voice while you record and stands still when nothing happens.
- The menu opens with the live state, and a transcript you click slides its Copied confirmation in from the side.
- Settings -> Recording shows your own trigger key working, with your double-tap and hold timing, and plays again when you change them.
- Settings -> Activity counts up, and its chart, top words, and top replacements are drawn to compare at a glance.
- Settings -> Output shows the pill at the opacity you pick, live while you drag the slider.
- The welcome window slides from page to page, shows the trigger key on the first page, and ticks its checklist as each check passes.
- Buttons, switches, sliders, steppers, fields, and progress bars respond to the pointer and to every press. With Reduce Motion on, nothing slides or bounces: states fade into each other, and the bars still follow your voice in place.
- New app icon: your voice as bars, and the cursor it becomes text at.

## [1.14.0] - 2026-12-16

### Added

- Cohere Transcribe 2.0 and Cohere Transcribe 2.0 Nano in the Model library (`wh engine mlx cohere-transcribe-2` or `cohere-transcribe-2-nano`). On this Mac both made no errors on English and German test recordings or on a 10-minute file of 1,720 words, which took 7 seconds on 2.0 and 3.4 seconds on Nano. Qwen3-ASR made 237 errors on the same file. 14 languages, including English, German, French, Spanish, Arabic, Japanese and Chinese. Clean mode drops fillers.
- Two more read-aloud voice models next to Kokoro, chosen in Settings -> Voice or with `wh config`:
  - Phonon 31M by Gradium: 42 English voices, starts speaking at once, about 110 MB, and the least memory. It reads 10 minutes of text in about 12 seconds.
  - Ming-3.0 TTS 0.5B by inclusionAI: the most natural of the three, 5 English voices, a 3 GB download.
  Both speak at a fixed speed. `wh whisper --voices` lists the voices of the model in use, `wh models download phonon` or `ming` fetches them, and `wh doctor` checks the one in use.

### Changed

- Qwen3-ASR and the Kokoro voice now run on [mlx-audio](https://github.com/Blaizzy/mlx-audio), which the Model library engine already used, instead of `qwen3-asr-mlx` and `kokoro-mlx`. On this Mac, with the same model files and settings, the text is the same and it is faster: a 10-minute recording on Qwen3-ASR 0.6B takes 21 seconds instead of 66 inside the app, and Kokoro reads 11 minutes of text in 17 seconds instead of 21. Voices, languages, speed, Vocabulary hints and the 48 kHz playback stay as they were. Two packages fewer to install.
- mlx-audio 0.6.12.

## [1.13.2] - 2026-12-16

### Fixed

- A microphone that does not answer no longer freezes the service. When macOS kept the audio system waiting (for example on an unanswered permission dialog), starting a dictation or `wh listen` waited forever and every later command got "Service is busy" until a restart. Opening the microphone now gives up after 8 seconds with a message that says what to check, later attempts fail at once while macOS is still stuck, and everything else keeps working.
- `wh update` on a source install keeps the dependency versions the release was tested with. It ran an eager `pip` upgrade that moved dozens of packages past `uv.lock`; it now installs the lock the way `./setup.sh` does.
- `wh uninstall` asks before it deletes `~/.whisper`, and says that this includes the transcription history and its recordings.
- `wh transcribe` on a file with no speech says "No speech detected" with Whisper-family engines instead of returning "Thank you.". The file gets the same speech check as a dictation first.
- iPhone and iPad: starting a recording no longer freezes the app when iOS is slow to start the microphone. The audio setup runs off the main thread, and a start that takes more than 10 seconds says so instead of hanging.
- Android: a recording that is being transcribed is no longer lost when Android closes the app in the background. A foreground service with a quiet notification keeps it running until the text is saved; it works without the notification if that permission is denied.

## [1.13.1] - 2026-12-15

### Fixed

- Long recordings and long read-aloud texts no longer run the Mac out of memory. The MLX runtime kept every freed buffer, so two minutes of Qwen3-ASR audio held about 20 GB, a ten-minute file or a ten-minute Kokoro read-aloud reached 36 GB and more, macOS started closing other processes, and the service died. The service now caps that cache at 1 GB for Parakeet, the Model library, Qwen3-ASR, and Kokoro. The same ten-minute file peaks at 4 to 8 GB depending on the engine, and Qwen3-ASR and Kokoro finish sooner.
- Settings -> Vocabulary opens at once with a large replacement list. With a few thousand imported rules the menu app froze at full CPU, because every row was built up front.
- Retry and Try again on a model card in Settings repair a model whose files are damaged on disk: after a failed load, the next attempt checks the files against the copy's own version and fetches the damaged ones again. It used to fail the same way every time.
- Replay tutorial starts on the first page. After finishing the tutorial once, it reopened on the last page.
- Activity counts words the way `wh stats` does. "don't" was split in two, so the panel showed a higher total than the CLI and listed "don" as a top word.
- VoiceOver reads slider and stepper names once instead of twice, and says "Speak shortcut" instead of "Speak shortcut shortcut".
- `wh doctor` names the Python of this install in its spaCy hint. A bare `python -m spacy download` pointed at a different interpreter on Homebrew and source installs.
- Spoken punctuation no longer doubles the marks the engine adds on its own. "lazy dog, period. New line." used to come out as "lazy dog,.." and "walk, question mark." as "walk,?."; it is now "lazy dog." with a line break and "walk?". "scratch that" also takes the engine's trailing mark with it.
- Whisper large-v3 turbo in the Model library, and remote servers that take a prompt, keep sentence-ending punctuation and capitals when Vocabulary rules are on. The hint list ended without a full stop, and Whisper copied that style.
- `wh doctor --report` no longer contains the second and later lines of a dictation with line breaks. The service now writes every log entry on one line, and the report drops the lines an older entry ran onto.
- The remote server, Ollama, and LM Studio addresses refuse a host written as one number, hex, or fewer than four groups, such as `http://134744072/v1`. It was accepted as a local-network name over `http://`, but the system reads it as an internet address.
- `wh start`, `wh restart`, and `wh backend` return once the service takes commands. The next command in a script used to report "Service not running". A start that first downloads a missing model says so instead of pausing silently.
- `wh models download <name>` repairs a model whose files are damaged on disk: it checks the copy against the Hub's file list and fetches what is missing or the wrong size. It used to answer "already on this Mac". `wh doctor` reports the running service's engine problem and names that command, and `wh transcribe`, `wh listen`, and `wh whisper` say why the model could not be loaded instead of "Model reload failed".
- Switching to WhisperKit without `whisperkit-cli` names the command that installs it, `brew install whisperkit-cli`. The message and the docs pointed to `wh doctor --fix`, which installs it only when WhisperKit is already the selected engine.
- The overlay shows the whole microphone error. Long errors were cut after two lines, which hid the fix at the end.
- The menu bar panel keeps the "Engine" label on one line. A long engine name, such as Model library with its model or a remote host, squeezed it into one or two letters per line. The download line keeps its percent, and "Yesterday" no longer breaks into two lines in Recent.
- Several `wh` calls at the same moment get "Service is busy" instead of "Cannot connect to service. Try: wh restart".
- `wh restart` no longer rebuilds the menu app on every run after a source file changed only its timestamp.
- `wh config edit` accepts an `$EDITOR` with arguments, such as `code -w`, and says so when the command does not exist instead of ending in a Python traceback.
- `wh config` no longer crashes on a terminal that reports no width or on a hotkey value that is not text. The editor keeps the saved value on screen when an entry is refused, refuses numbers the service would replace with its default, refuses a shortcut another action already uses, and saves shortcuts in the same spelling as the menu app.
- A `config.toml` that does not parse is backed up once per broken version instead of on every command, and `wh doctor` reports it instead of showing a green check.
- Grammar results no longer carry two trailing spaces before a line break.
- `wh replace add` refuses an empty spoken form instead of reporting it added. `wh transcribe` names an unknown option. `wh listen` refuses negative seconds. `wh remote use` and `wh engine remote` print one hint instead of two run together.
- `scripts/release.sh` refreshes the local install, so the releasing checkout's `wh version` and About panel show the new version.
- Mobile: removing the selected pack never switches recording to the remote server on its own. A configured server could be picked as the fallback, which would have sent the next recording off the phone.
- Mobile remote server refuses a host written as one number, hex, or fewer than four groups, like the Mac. A connection check that finishes after the address was edited no longer shows its result under the new address.
- Mobile: silence is not turned into text. Qwen3-ASR on Android no longer decodes parts with no sound, and the remote server gets a recording without its quiet start and end. A recording with no sound says "No speech was detected."
- Android: Back on the first screen sends the app to the background instead of closing it. Closing lost a recording that was being transcribed or kept for Try again. Back in setup goes one step back.
- Android keyboard: New line acts like Enter (a line break in fields with several lines, the field's own action in single-line ones), Delete removes whole characters such as emoji, the navigation bar no longer covers the bottom row, the keyboard stays visible with a hardware keyboard attached, and "No transcript yet" shows in the keyboard instead of a toast Android drops.
- Mobile spoken punctuation takes the engine's own marks with it, as on the Mac: "lazy dog, period. New line." gives "lazy dog." and a line break. A filler written as its own sentence ("Android. Um. The") no longer leaves two full stops.
- Mobile pack downloads: a full disk ends the download with an error instead of hanging, "Trying again in N s" counts down, and an installed pack that fails its file check shows "Needs repair" with Resume instead of "Download paused at 629 MB of 629 MB".
- Mobile history: times follow the phone's time zone and its 12 or 24-hour setting, a history file with more than 500 entries shows the latest 500, a double tap on a trash icon can no longer confirm the delete dialog, and a copy or export too large for the Android clipboard reports an error. The export and the result chip name the language ("English (US)", "Detected automatically") instead of the raw locale.
- Mobile modes: the edit sheet no longer crashes when it closes with the keyboard open, an empty name or instruction is flagged instead of ignored, and a long instruction no longer stretches its card over several screens.
- Mobile setup: "More choices" updates while it is open and offers Use for a pack that is ready, the Apple SpeechTranscriber card shows the system's own reason when it is unavailable, and the microphone and keyboard status refresh when you come back from system Settings.
- iPhone and iPad: microphone messages say whether iOS will ask or whether access is turned off in Settings, the app says "this iPad" on an iPad, right-to-left transcripts align to the right, and the layout and the keyboard header hold at the largest text sizes.

### Builds

- The macOS bundle includes the menu app and native speech helper for Apple Silicon.
- No mobile builds ship with this release; the 1.11.1 Android preview APK stays current.

## [1.13.0] - 2026-12-08

### Added

- `wh whisper --speed <0.5-2.0>` sets the speaking rate for one call. `[kokoro_tts] speed` (default `1.0`) sets it for the CLI and the ⌥T shortcut, and `wh config` edits it.
- `wh whisper --output FILE` writes the speech as a WAV file instead of playing it; `--output -` writes it to stdout. The WAV is 24 kHz, mono, 16-bit PCM, written whole or not at all.
- `wh whisper --voices` lists the Kokoro voices on this Mac with their language and marks the default, the most natural voices, and the one in use.

### Changed

- The default voice is Heart (`af_heart`), the only voice Kokoro grades A. Configs that already set `voice = "af_sky"` keep Sky; pick Heart in Settings -> Voice or with `wh config`.
- `--voice` and the voice in `wh config` are checked against the voices on disk. Japanese and Mandarin voices are refused with the reason: their text packages are not part of the install.
- `wh whisper` options are strict: an unknown option or a missing value is an error instead of being spoken. Text that starts with `--` goes after `--`.

### Fixed

- A failed `wh whisper` always exits non-zero with one line on stderr. Synthesis and playback errors and an unknown voice used to end with no sound and exit 0; text with no words (such as `...`) is refused instead of played as a short breath. Ctrl+C exits 130.
- `wh whisper` with `--output` or `--speed` refuses to run against an older service that would ignore the option and play the audio aloud.
- ⌥T shows "TTS error" when synthesis or playback fails instead of going idle without a sound.

### Builds

- The macOS bundle includes the menu app and native speech helper for Apple Silicon.
- No mobile builds ship with this release; the 1.11.1 Android preview APK stays current.

## [1.12.0] - 2026-11-30

### Added

- Remote server engine (`remote`): sends each finished recording to a speech-to-text model on a cloud service, a server on your network, or another app on the Mac, through the OpenAI-compatible `POST /audio/transcriptions` API.
- Remote server presets for OpenAI (`gpt-transcribe`), Groq (`whisper-large-v3-turbo`, `whisper-large-v3`), and Mistral (`voxtral-mini-transcribe-3`), plus any server with that API, such as mlx-audio, vLLM, LocalAI, or a WhisperKit server.
- The remote engine is never the default and never an automatic fallback. The macOS app asks you to confirm before switching to a server that is not on the Mac and names the host.
- Every engine card, the menu bar, and `wh models` say where a model runs: This Mac, Local network, or Internet.
- Remote server API keys are stored in the macOS login Keychain, one entry per server. They are never written to `config.toml`, never logged, never passed on a command line, and never sent to another server. `LOCAL_WHISPER_REMOTE_API_KEY` is read only when the Keychain has no key for that server.
- The remote engine requires `https://` for internet hosts, accepts `http://` only for this Mac and private-network addresses, refuses addresses with a user name or password, refuses redirects, and always verifies certificates.
- Long recordings sent to a remote server are split at a quiet moment to respect `max_upload_mb` (default 24) and `max_chunk_seconds` (default 600). Rate limits and server errors are retried with backoff, and a request is sent once more without language or spelling hints if the server rejects them.
- Remote errors say what happened: key missing or rejected, model not found, server unreachable, recording too large, rate limit or quota.
- `wh remote` shows the remote server and sets it up: `set`, `preset`, `url`, `model`, `language`, `key` (hidden input, `--clear` to remove), `test`, and `use`. `wh engine remote` also switches to it.
- Model library engine (`mlx`): more on-device models through the MLX audio runtime, loaded only when you select it. Fluid Speech Pro (English and 24 European languages, about 2.4 GB, removes fillers and repeated words itself), Whisper large-v3 turbo (99 languages including Persian, about 1.5 GB, accepts Vocabulary spellings as hints), and Nemotron Unified 0.6B (25 European languages, about 0.7 GB).
- `mlx.model` also takes any Hugging Face repo id of an MLX speech model or a folder path. Switch with `wh engine mlx [model]`, or pick a model with its size in Settings.
- Persian and other languages outside the European set have an in-process option, Whisper large-v3 turbo, next to Qwen3-ASR and WhisperKit.
- `wh models` lists every model with its state, size, and location. `wh models download <name>` and `wh models remove <name>` manage one model.
- `HF_ENDPOINT` selects a Hugging Face mirror for model downloads. `HF_TOKEN` is sent only to that endpoint.
- macOS Transcription panel: one card per engine with a state pill, where the model runs (This Mac, Local network, or Internet with the host), its size on disk or download size, and its folder with a Finder button once it is on disk.
- macOS downloads show bytes, speed, and time left with Cancel, and "Resume download" for a partial one. A download larger than 500 MB or of unknown size asks first and shows the size and free space. Failures show the reason with Retry and Dismiss.
- macOS Model library settings: model picker with sizes, a custom model or folder field, language, "Remove fillers and repeats" for Fluid Speech Pro, Vocabulary hints for Whisper, and Remove for each downloaded model except the one in use.
- macOS Remote server settings: service picker (OpenAI, Groq, Mistral, My own server), server address, an API key saved in the Keychain and never shown again, model with the server's own list after Check connection, language, and Advanced options for Vocabulary spellings, spelling hints, timeout, upload limit, and longest request.
- The menu bar panel shows download progress with Cancel, "Switching to ...", an engine problem with Download or Try again, or Ready. Engine entries say Not set up, Internet (host), or Download with the size, and "Sending audio to host" shows while audio goes to a server.
- The menu bar icon shows a slashed waveform when the service is not running and a warning when the speech engine has a problem.
- Onboarding has a speech model step with the same engine cards as Settings, shows permission results as soon as macOS answers, and ends with a checklist.
- The Advanced panel shows each permission's state and a speech model storage row with used and free space; Run wh doctor opens Terminal.
- About credits mlx-audio, Fluid Speech Pro, Whisper, and Nemotron, with the Fluid Speech Pro attribution.
- `LocalWhisperUI --snapshot <folder> [--appearance light|dark]` renders every panel off screen to PNG files and quits.
- Mobile remote server: the same services and rules as the Mac, with Check connection, a confirmation before the first use of an internet server, the destination shown on the Record screen, and the engine and host saved with each history entry. Keys live in the Keychain on iPhone and are encrypted with the Keystore on Android, never in backups.
- The Android keyboard has an "Insert latest transcript" key.
- Mobile language choice reaches the engine on both platforms, "Detect automatically" is a language choice, and the app warns when the selected pack does not support the chosen language.

### Changed

- One downloader fetches every model. It knows the size before it starts, refuses a download that would leave less than 1 GB free, shows bytes, speed, and time left, can be canceled at any moment, and continues from the last byte after a cancel, a dropped connection, or a restart. It verifies checksums, retries with backoff, and explains failures in plain words (no internet, model not found, needs an approved Hugging Face account, disk full).
- An interrupted download continues instead of starting over, and setup and `wh update` no longer stop a model download after 3 minutes.
- Dictation keeps working on the current engine while another model downloads; the switch happens when the new model is loaded. A failed switch restores the previous engine and setting.
- Models load from the files on disk. When the model is already downloaded, starting the service does not contact Hugging Face.
- A model setting (`parakeet_v3.model`, `qwen3_asr.model`, `mlx.model`, `kokoro_tts.model`) is a Hugging Face repo id or the path of a folder that already holds the model. Local Whisper never deletes such a folder.
- WhisperKit models are downloaded by Local Whisper into `~/.whisper/models` with the same progress, cancel, and resume. An existing copy under `~/Documents/huggingface` is still used. WhisperKit still needs `whisperkit-cli` (`wh doctor --fix` installs it) and runs on this Mac only; use the remote engine for a WhisperKit server on another machine.
- If the engine cannot start (model missing, load failed, server unreachable), the service stays up, shows the reason in the menu bar and Settings, and tries again on the next dictation or when you press Download or Try again. It no longer exits. Missing Microphone permission no longer stops the service either.
- Ollama and LM Studio can run on this Mac, on your local network over `http://`, or on an `https://` host. `http://` to an internet host is refused.
- Turning grammar on before Ollama or LM Studio is running keeps it on and connects when the server appears.
- Grammar failures report the server's real HTTP status, and with notifications on, a "Grammar skipped" notification says the raw transcription was delivered.
- `wh doctor` checks the Ollama and LM Studio servers at their configured addresses, and the remote server when it is the active engine.
- A missing Kokoro voice downloads when the service starts with text-to-speech on.
- Source setup (`./setup.sh`) installs the exact dependency versions from `uv.lock`, installing `uv` with Homebrew if needed, and prepares the model with the same downloader the app uses.
- Parakeet-TDT v3 stays the default engine. Updated parakeet-mlx to 0.8.0 and added mlx-audio 0.6.8 for the Model library.
- The macOS confirmation for a server that is not on this Mac also appears when the address or service changes while the remote engine is in use. An internet server without a saved key shows "No key".
- The macOS engine picker changes only after the service confirms the switch.
- WhisperKit downloads like every other model in the macOS app, with progress; its server address fields moved under Advanced.
- The Voice panel shows the Kokoro voice size, progress, Cancel, and Try again, and the filler toggle explains the new rule.
- Only one copy of the menu bar app runs at a time. Restarting the service from the app no longer closes the Settings window. Notification permission is requested only when you turn notifications on.
- The mobile Models tab lists only packs that run on the phone: WhisperKit Large v3 Turbo, Apple SpeechTranscriber, Remote server, and Local Cleanup on iPhone; Parakeet-TDT 0.6B (new downloads get the Ultra edition), Qwen3-ASR 0.6B, Remote server, and Local Cleanup on Android. The MLX and Kokoro catalog entries are gone.
- Mobile pack downloads confirm the size and free space and warn on mobile data, can be stopped and resumed (also after the app was closed), and check every file against its checksum at a pinned revision. Errors appear on the pack's card, and removing a pack asks first.
- Mobile packs and history live in the app's private storage and are not included in backups. History keeps the latest 500 entries.
- Mobile recordings show a Preparing state while the model loads and a Stop button while transcribing. Android splits long recordings into parts.
- Mobile text cleanup keeps "like", "you know", and "I mean", leaves decimals, domains, and times intact, and handles Persian and CJK sentence marks.
- Mobile auto-copy is off for new installs. Copies are local-only on iPhone and marked sensitive on Android.
- The iPhone keyboard runs without Full Access, so it has no mode marker keys and no haptics. The Android keyboard no longer has mode marker keys.

### Fixed

- The hallucination filter runs only for Whisper-family engines (WhisperKit, the remote server, and Whisper models in the Model library). It removes stock phrases only as a whole line, or a few unmistakable ones as a separate trailing sentence, so sentences such as "turn the music down" or "see you next time" are no longer deleted.
- Filler removal no longer deletes real words. "uh", "umm", "hmm", and "mm-hmm" are always removed; "um", "er", "ah", and "oh" only between pauses in English text; nothing next to a number is touched ("5 mm"). German "Er kommt um 5 Uhr" stays intact.
- A failed auto-paste shows "Paste failed. Text copied." and leaves the text on the clipboard.
- Auto-paste keeps a copied image, file, or rich text on the clipboard instead of replacing it with empty text.
- Long recordings mark parts that failed to transcribe in the text and show "Copied with gaps" or "Pasted with gaps", with a notification when notifications are on.
- A failed model reload no longer blocks the service until restart.
- Crash recovery replays an interrupted recording once, so audio that crashes the engine cannot crash every restart.
- A wrong value or type in `config.toml` prints a warning and uses the default for that field; it can no longer stop the service from starting.
- `wh listen` and `wh transcribe` run under the same watchdog as dictation. Esc no longer cancels `wh listen`.
- WhisperKit's model status no longer always reads "not downloaded".
- Text-to-speech shows "Voice not ready" when the Kokoro voice is not downloaded, instead of staying silent.
- Filler removal restores the capital letter of the word that opens the sentence after a removed filler ("Um, turn it down" becomes "Turn it down").
- On mobile, leaving the app, a call, or a disconnected microphone finishes the recording and transcribes it instead of deleting it. The recording is kept until its text is saved, with Try again and Delete.

### Security

- `wh doctor --report` redacts every log line that can contain transcript text.
- Grammar requests to Ollama and LM Studio never follow redirects, and LM Studio's placeholder key is not sent to an internet host.

### Removed

- The stale `scripts/build_app.sh` and `scripts/install_app.sh`. `./setup.sh` and `wh build` build the menu app.

### Builds

- The macOS bundle includes the menu app and native speech helper for Apple Silicon.
- No mobile builds ship with this release; the 1.11.1 Android preview APK stays current.

## [1.11.3] - 2026-11-29

### Changed

- Updated qwen3-asr-mlx to 0.3.0. Its log-mel frontend now matches the Whisper feature extractor Qwen3-ASR is trained on, so the Qwen3-ASR engine gets the input the model expects. kokoro-mlx is 0.1.4.
- Updated mobile packages and build tooling: sherpa-onnx 2.0.1, Android Gradle Plugin 9.5.0 and Gradle 9.8.2. The mobile dependency lock resolves on Flutter 3.50.1.
- CI actions are pinned to commit SHAs.

### Security

- Updated filelock to 4.2.1, which fixes 16 advisories in its file locks, including [GHSA-v4x8-3wr5-3wq8](https://github.com/advisories/GHSA-v4x8-3wr5-3wq8) and [GHSA-69hj-f68j-2879](https://github.com/advisories/GHSA-69hj-f68j-2879). Homebrew installs get it with this release.
- Updated setuptools to 84.1.0 ([GHSA-xmj3-9gf7-h52w](https://github.com/advisories/GHSA-xmj3-9gf7-h52w)).

### Builds

- The macOS menu app and native speech helper are unchanged from 1.11.2, and the Homebrew formula keeps the 1.11.2 bundle.
- No mobile builds ship with this release; the 1.11.1 Android preview APK stays current.

## [1.11.2] - 2026-10-22

### Changed

- Python dependencies are locked in `uv.lock`, generated by `uv lock` for Apple Silicon macOS, replacing `requirements.lock` with the same resolved versions. CI tests Python 3.11 and 3.12 against it, and Dependabot updates the pin and the lock together.

### Security

- Updated certifi to 2026.10.19, which drops the `emSign ECC Root CA - G3` root whose intermediate CA keys were compromised ([GHSA-6q48-6c7w-9gw2](https://github.com/certifi/python-certifi/security/advisories/GHSA-6q48-6c7w-9gw2)). Homebrew installs get it with this release.

### Builds

- The macOS bundle includes the menu app and native speech helper for Apple Silicon.
- No mobile builds ship with this release; the 1.11.1 Android preview APK stays current.

## [1.11.1] - 2026-10-15

### Changed

- Updated Python dependencies, including Pydantic 2.14.1, huggingface-hub 2.2.0, MLX 0.32.4, and kokoro-mlx 0.1.3, and refreshed the Python 3.11 dependency lock.
- Updated mobile build tooling and packages: Gradle 9.8.1, Kotlin 2.4.21, argmax-oss-swift (WhisperKit) 1.1.1, and the latest compatible Flutter packages. The Android app compiles Kotlin through the Android Gradle Plugin's built-in Kotlin support.
- The iOS app requires iOS 16 or later, the minimum argmax-oss-swift (WhisperKit) declares.
- The mobile Qwen3-ASR catalog entry describes the model family as multilingual with model-side language detection.
- Python sources use current Python 3.11 typing idioms, and lint covers tests.
- CI runs the Swift and Flutter jobs only when their sources change, validates documentation pull requests without deploying them, and Dependabot groups updates into one monthly pull request per ecosystem.

### Fixed

- Android release builds declare the `INTERNET` permission, so model packs download instead of failing with a host lookup error ([#33](https://github.com/gabrimatic/local-whisper/issues/33)).
- Documentation matches current behavior: `wh listen` records until Ctrl+C with a 10 minute cap, the menu bar and settings tables reflect the current panels, Accessibility setup names the real runtime entry, mobile MLX and Kokoro packs are marked as catalog-only, and the macOS 26 requirement for the menu bar app and the Python 3.11/3.12 requirement are stated.

### Builds

- The macOS bundle includes the menu app and native speech helper for Apple Silicon.
- The Android arm64 APK is a preview build signed with a development key. Its signing key differs from the 1.11.0 preview, so uninstall 1.11.0 before installing it. Uninstalling clears local history and settings; 1.11.0 could not download model packs, so there are no models to lose.
- App Store and Play Store publishing are not configured.

## [1.11.0] - 2026-10-02

### Added

- Custom mobile modes apply supported offline formatting instructions and can be deleted from the Modes tab.
- Native speech integration tests select the correct iOS or Android engine and can download a verified model pack into the current app container.

### Changed

- Updated Python and Flutter dependencies, including Pydantic 2.13.5 and sherpa-onnx 1.13.8. Refreshed the Python 3.11-compatible dependency snapshot without the obsolete Git install pin.
- Updated GitHub setup actions, Android Gradle Plugin to 9.4.1, Gradle to 9.8.0, and Kotlin to 2.4.20. The iOS app now requires iOS 15 or later.
- Aligned desktop, mobile, and keyboard bundle versions for this release.

### Fixed

- CLI transcription and microphone jobs return the macOS overlay to Ready after completion or failure instead of leaving it stuck on Polishing.
- Mobile preference writes and model-state updates preserve concurrent changes; malformed saved entries no longer discard other valid entries, and recording limits remain within the settings controls' supported ranges.
- iOS setup and speech channels register with the scene's Flutter controller. Invalid microphone formats return an error instead of crashing, and transcription requests background execution time while completing.
- Mobile settings, mode edits, model removal, failed downloads, and setup replay recover without stale selections or orphaned recordings.
- Swift settings callbacks explicitly run on the main actor through bindings that also compile on Swift 6.2. Native CI tests run on macOS 26 to match the speech runtime requirement.
- The macOS About panel reports the repository's PolyForm Noncommercial license.
- Rebuilding the macOS app replaces executables atomically, preserving running processes and avoiding stale code-signature cache failures on the next launch.
- Dependency checks validate the installed Pydantic/core pairing instead of requiring an obsolete version.
- Source distributions include the native macOS sources and current documentation while excluding generated build caches.
- The release script requires a test environment and waits for branch CI before publishing a tag; future releases also update mobile and keyboard metadata.

## [1.10.1] - 2026-07-24

### Fixed

- Fixed Homebrew upgrades continuing to launch an older per-user menu app. The service now prefers the UI bundle installed with its current Homebrew version, and the formula packages both the menu app and native Apple Speech helper.

## [1.10.0] - 2026-07-24

### Added

- Added first-class Qwen3-ASR 1.7B and 0.6B MLX model choices across configuration, macOS Settings, CLI configuration, setup, model download/status handling, and documentation. The higher-quality 1.7B variant remains the default; 0.6B offers lower memory use and latency.
- Added Qwen3-ASR context and hotwords through the owned `qwen3-asr-mlx` 0.2.0 runtime. When Vocabulary is enabled, Local Whisper passes its spoken-to-preferred word list to both supported Qwen variants through an explicit engine and model capability, capped at 4,096 characters per request.
- Added capability-matrix coverage proving that Parakeet-TDT, WhisperKit, and Apple SpeechTranscriber never receive Qwen vocabulary context.

### Fixed

- Fixed the WhisperKit engine card missing the size readout and Remove button that every other engine has: WhisperKit's on-disk Core ML model is now managed like the rest, so its card shows how much disk it uses and can free it, instead of being treated as an unmanaged external model.
- Fixed active transcription model changes made through `wh config` being reported as applied live without actually reloading the engine.
- Fixed source distributions accidentally including local Flutter build and tool caches.

## [1.9.0] - 2026-07-16

### Added

- Added a rich menu bar panel replacing the plain dropdown: live status with waveform and timer while recording, quick toggles for paste-at-cursor, replacements, read-aloud, and sounds, engine and grammar pickers fed by the live engine registry, recent transcriptions with click-to-copy and audio reveal, and a Start button when the background service is down.
- Added inline switch feedback on engine cards, determinate download bars with a real total from a repo-size preflight, and busy-gating so actions the service would reject are disabled instead of failing silently.
- Added a capture mode that pauses shortcut interception while a keybinding recorder is armed, so currently-bound combos reach the recorder and show their conflict instead of firing the action.

### Changed

- Redesigned the entire macOS settings window on a new design system: a graphite brand sidebar with grouped navigation and a live service pill, card-based panels with inline descriptions instead of hover tooltips, and consistent light and dark appearances.
- Rebuilt onboarding and the settings window as proper window scenes with reliable activation, ordering, and close behavior, replacing the old Settings scene and hand-made window hacks.
- The Activity panel, folder shortcuts, and history captions now follow the configured backup directory instead of assuming `~/.whisper`.

### Fixed

- Fixed the onboarding "Get started" button doing nothing, engine and grammar switches silently reverting while the service restarts, stale error text resurfacing after successful work, frozen download bars after a service crash, and the overlay freezing on screen when the service dies mid-recording or a display disconnects.
- Fixed config edits applying out of order: service-side message handling is now strictly serial, queued edits replay only after the reconnect snapshot, and no-op writes no longer reload the active engine.
- Fixed replacement-rule editing creating case-duplicate or orphaned rules, and made vocabulary import tolerant of header rows, arrow files with commas in values, and TOML-escaped lines pasted from config.toml.

## [1.8.0] - 2026-07-14

### Added

- Added Apple SpeechTranscriber as a first-class on-device transcription engine on supported macOS 26 and iOS 26 hardware, using Apple's final-transcription preset and an explicit locale for highest-quality completed recordings.
- Added a shared native Swift speech core plus a bundled macOS helper, so the Python service can use SpeechAnalyzer without a cloud service or a second model server while preserving lazy loading.
- Added real Apple language-asset management through `AssetInventory`: Settings and model management report support, availability, download progress, installation state, and Local Whisper's reservation release instead of inferring readiness from files.
- Added Apple Speech settings and status across the CLI, config, IPC, macOS app, Flutter model library, and native iOS bridge, with locale-aware model preparation and clear unsupported-device guidance.
- Added native Swift unit coverage, Python engine/config/switching/IPC tests, Flutter model tests, and an iOS integration path for Apple SpeechTranscriber capability and transcription behavior.

### Changed

- Engine switching now prepares the selected Apple locale before unloading the current transcription engine and preserves the exact installation error when preparation fails.
- iOS refreshes Apple speech asset state when the selected locale changes; Android hides the Apple-only engine while retaining the existing on-device sherpa-onnx path.
- Updated product, architecture, privacy, configuration, testing, CLI, mobile, and troubleshooting documentation for Apple's managed on-device speech assets and supported-platform boundaries.

## [1.7.0] - 2026-07-14

### Added

- Rebindable shortcuts: the proofread, rewrite, prompt-engineer, and read-aloud shortcuts are now editable in Settings → Shortcuts through a click-and-press recorder (and via `wh config`), with live validation, conflict detection that names the clashing action, reset-to-default, and the option to disable an action entirely. Keys accept ctrl/alt/shift/cmd plus a-z, 0-9, f1-f12, or common punctuation, and changes rebind the running service with no restart.
- Paste transform results in place: proofread, rewrite, and prompt-engineer results now replace the selected text where it sits by default and are still copied to the clipboard as a backup (`[shortcuts] paste_result`); set it to false for copy-only.
- Hold-to-record threshold (`[hotkey] hold_threshold`): a separate knob, with a slider in Settings → Recording, for how long the trigger must be held before hold-to-record engages; 0 keeps the historic behavior of following the double-tap window.
- Editable dictation commands: the Voice panel gained a full editor to add, override, or remove spoken commands (previously a read-only list), showing the real merged command set; commands are also managed from the CLI.
- `[dictation] strip_fillers` toggle: turn off English filler removal ("um", "uh", "ah", "er") when dictating in languages where those are real words, such as German.
- Live testers in Settings: "Try it out" boxes in the Vocabulary and Voice panels run your sample text through the real replacement and dictation engines in the service and show input to output, including which rule fired or that none matched.
- Inline dictionary editing: edit an existing replacement rule in place, and set an empty replacement to delete a word from transcripts entirely (with the surrounding spacing and punctuation tidied up).
- `wh replace export <file>` and `wh replace test "..."`: export your dictionary to round-trippable CSV, and dry-run a sentence to see exactly what the current rules would produce.

### Changed

- Settings now apply immediately instead of prompting for a restart: the trigger key, transform shortcuts, read-aloud shortcut, and replacement/dictation edits (from the app, `wh config`, or `wh replace`) all hot-reload the running service, and engine and grammar-backend switches happen in place and roll back to the previous working state if the new one fails to start.
- Rewrote the vocabulary replacement engine: all-lowercase replacements now mirror the matched casing ("gonna" to "Going to", "GONNA" to "GOING TO") while replacements containing any uppercase stay literal, longer phrases win over shorter overlapping ones, rules anchor on word edges so terms like "c++", ".net", and "e.g." match, and extra spaces between words are tolerated.
- The completion status now reports what actually happened — "Replaced!" or "Pasted!" with a character delta — instead of always saying "Copied!".
- Your clipboard is saved and restored as a full snapshot across all types, so images, files, and rich text survive a transform or read-aloud instead of being replaced with plain text.
- Esc during read-aloud is only intercepted while audio is actually playing; during the potentially long preparation phase it now goes to your frontmost app.
- Shortcut hints throughout the app (menu bar, onboarding, and the cheatsheet) now show your actual configured combos and hide any action you have turned off, instead of hardcoded defaults.
- Bulk dictionary import is now a single atomic write with a stronger CSV/TSV parser (Excel BOM and CRLF handling, quoted fields, format detected once from the first line) and reports how many rules were added versus updated.
- Config edits made while the service is down or restarting now queue and replay on reconnect instead of silently vanishing, and slider drags commit once on release rather than rewriting config.toml dozens of times per second.

### Fixed

- A corrupt `config.toml` no longer wipes your settings: on a parse error the file is backed up to `config.toml.broken-<timestamp>`, the service runs on defaults, and writes are refused until it parses again so a later save cannot overwrite your real file. Replacement values containing newlines, tabs, or control characters are now escaped instead of corrupting the file on the next read.
- Concurrent config edits no longer clobber each other — writes merge under a lock against the current file rather than a stale in-memory snapshot — and a refused write now rolls back the in-memory value and re-syncs the UI instead of leaving a phantom edit on screen.
- Text transforms no longer damage the surrounding text: a double-clicked word's trailing space, a triple-clicked paragraph's newline, and leading indentation are preserved, and long proofread jobs keep bullet lists and line breaks instead of collapsing them.
- The grammar cleaner no longer deletes your own words when a sentence legitimately begins like "Sure, ..." or "Result: ...", or when the input was itself quoted or fenced.
- Fixed nothing-selected transforms and read-aloud acting on stale clipboard contents, and the trigger combo (for example Opt+T) typing a stray character like "†" into your document when pressed while the app was busy.
- A transform shortcut such as Ctrl+Shift+G no longer also fires when extra modifiers are held (Ctrl+Shift+Cmd+G), so it stops colliding with other apps' shortcuts, and two actions can now share a key with different modifiers.
- Fixed dictation commands corrupting one another: one command's output is no longer re-matched by another (a macro containing the word "period" stays literal), paired open/close quote commands produce "hi" rather than " hi ", "scratch that" also removes a just-dictated terminator, a newline from "new paragraph" survives the following punctuation command, and a custom "Period" override now replaces the built-in "period" instead of losing to it.
- A grammar backend started after Local Whisper (for example launching Ollama later) no longer stays dead for the whole session — it reconnects on its own and the transform shortcuts light up when it appears.
- Fixed the dictation hotkey going permanently silent: a watchdog restarts the key listener if it dies, and an error in a key callback no longer kills it for good.
- The Ollama and LM Studio model probes no longer silently overwrite your configured model when it is missing from the server; they keep your choice, list it first, and warn you to pull it.
- A wedged local model can no longer permanently disable every shortcut and TTS: transform calls run under a length-scaled timeout, and oversize selections are rejected (over 30,000 characters for transforms, 20,000 for read-aloud) so an accidental Select-All cannot pin the model for minutes.
- Fixed a function-key or other non-modifier recording trigger typing its own keystroke into the app you were dictating into; the trigger key is now suppressed while configured, and `wh config` now lists function keys as trigger options.

## [1.6.15] - 2026-07-06

### Fixed

- Fixed macOS asking for Accessibility/Microphone again after every Homebrew Python upgrade: the service now runs through a frozen interpreter copy (`.venv/bin/local-whisper`) with a stable TCC identity, permission dialogs show "local-whisper" instead of "python3.x", and `wh doctor` reports whether the runtime identity is stable.
- Fixed changing the Parakeet model from Settings only taking effect after a service restart: the `[parakeet_v3]` config section now syncs the in-memory config, and a failed engine switch no longer writes the literal string "None" into `config.toml` during rollback.
- Fixed `wh stop`/restart hanging forever when a transcription or grammar call wedged past its watchdog timeout: abandoned watchdog workers no longer block process exit.
- Fixed hotkey suppression, shortcuts, and TTS going silently dead until restart when macOS disables the keyboard event tap under load: the tap now re-enables itself.
- Fixed `config.toml` corruption on crash mid-write: all config rewrites now land atomically via a temp file and rename.
- Fixed a race where cancelling with Esc at the moment a hold-recording was released could still send the discarded audio through transcription.

## [1.6.14] - 2026-06-16

### Fixed

- Fixed Dependabot handling for Pydantic by letting `pydantic` declare its exact `pydantic-core` ABI dependency instead of tracking incompatible standalone core bumps.

## [1.6.13] - 2026-06-16

### Added

- Added WhisperKit large-v3 `large-v3-v20240930_626MB` as the best-accuracy desktop and mobile WhisperKit preset.
- Added managed WhisperKit CLI discovery and doctor repair so `wh doctor --fix` can install the local WhisperKit runtime dependency.

### Changed

- Updated dependencies across Python, Flutter, iOS, and Android, including Pydantic 2.13.4, Parakeet MLX 0.5.2, PyObjC 12.2, SoundFile 0.14.0, Apple Foundation Models SDK 0.2.0, Sherpa ONNX 1.13.3, Android Gradle Plugin 8.13.2, and Kotlin 2.4.0.
- Updated Flutter model validation so stale WhisperKit snapshot folders are rejected and redownloaded instead of being treated as installed.

### Fixed

- Fixed post-sleep and stale microphone recovery by resetting the audio host on wake resync and closing a warmup event race that could miss the first live input signal.
- Fixed source/Homebrew LaunchAgent conflicts that could make macOS ask for permissions on multiple Python runtime identities.
- Fixed engine switching so managed model downloads and active model edits roll back instead of leaving `config.toml` pointing at a failed engine or model.
- Fixed `wh engine` so it waits for the restarted service to become ready and rolls back if the new engine cannot start.
- Fixed `wh transcribe` with WhisperKit by normalizing CLI string paths before engine invocation.
- Fixed WhisperKit runtime startup to use installed local CLI paths without adding `mlx-audio` or cloud transcription fallbacks.

## [1.6.12] - 2026-05-29

### Added

- Added a deterministic speech-filler filter for live dictation and `wh listen`, removing high-confidence fillers such as "um", "uh", "ah", "er", and pause-like "oh" before grammar correction.

### Fixed

- Kept meaningful phrases such as "uh oh" and "oh no" intact while filtering fillers.
- Made Retry Last run through the same dictation cleanup pass as normal recordings while preserving the original raw transcript in history.

## [1.6.11] - 2026-05-29

### Added

- Added inline Settings download progress and cancellation for managed MLX models and Kokoro preload without opening the dictation overlay.
- Added Settings and onboarding actions that request Microphone and Accessibility permissions directly, with System Settings fallback when macOS cannot show the prompt again.

### Fixed

- Fixed model cache truth in Settings so partial Hugging Face snapshots are shown as partial/resumable instead of downloaded.
- Fixed Settings model switching so failed or canceled downloads keep the current working engine loaded.
- Fixed stale macOS input recovery by adding retry backoff and a CoreAudio device-list refresh after PortAudio reset.
- Fixed microphone permission checks by shipping AVFoundation support instead of treating a missing permission framework as success.
- Fixed all-zero microphone failures to name the current input device, including virtual inputs such as BlackHole, instead of surfacing a generic model or mic error.
- Improved Settings light-mode contrast and removed selected-looking styling from external About links.

## [1.6.10] - 2026-05-27

### Fixed

- Kept idle-unloaded models from making the service report unhealthy, so setup, update, restart, and status readiness checks no longer wait on a resident model.
- Bounded model preparation checks during setup/update so a stuck local model check fails or skips instead of hanging indefinitely.
- Return a clear reload error if an on-demand model reload fails before transcription starts.

## [1.6.9] - 2026-05-26

### Fixed

- Fixed hold-to-record output so releasing the trigger key preserves hold mode and pastes the transcription at the active cursor.

## [1.6.8] - 2026-05-26

### Added

- Added hold-to-record paste output: holding the trigger key records until release and pastes the transcription at the active cursor, while double-tap recordings keep the normal clipboard output unless auto-paste is enabled.

## [1.6.7] - 2026-05-17

### Fixed

- Kept Homebrew self-updates from deleting the running Cellar before the updater finishes, then prepared models through the newly linked `wh` binary.
- Fixed Homebrew service PID detection for `/opt/homebrew/opt/local-whisper/bin/wh _run` launch paths so `wh status` and duplicate cleanup see the real process.

## [1.6.6] - 2026-05-17

### Fixed

- Made the menu bar update action use the same Homebrew/source-aware path as `wh update`, including model preparation, Swift UI rebuilds when needed, service restart, and a service-ready check before reporting success.
- Kept the recording overlay visible during live recording updates by repairing the panel when repeated `state_update` snapshots arrive, not only when the phase changes.
- Enforced one Local Whisper service per macOS user with a global per-user lock that is independent of `HOME`, and cleaned up legacy duplicate `wh _run` processes from older HOME-scoped lock paths.
- Added clearer top-level service control docs for `wh status`, `wh start`, `wh stop`, `wh restart`, `wh log`, `wh doctor`, and `wh update`.

## [1.6.5] - 2026-05-16

### Added

- Added a one-command installer (`install.sh`) that installs the Homebrew formula and runs guided first-time setup from Terminal.
- Added `wh setup` as the first-time setup command for Homebrew installs, covering config creation, model preparation, macOS permissions, and service startup.
- Added a dedicated installation guide with recommended, manual Homebrew, source, update, permission, and uninstall paths.

### Changed

- Made the README and `setup.sh` setup copy calmer and more direct while keeping the local model, privacy, and permission details explicit.

## [1.6.4] - 2026-05-12

### Changed

- Updated the Qwen3-ASR and Kokoro MLX package requirements to the current published releases.
- Let Qwen3-ASR use model-side language detection instead of forcing English.

## [1.6.3] - 2026-05-12

### Fixed

- Reset stale macOS input streams when the first recording after sleep, wake, or a long idle period opens with a PortAudio/CoreAudio error or returns all-zero audio, so hotkey recording and `wh listen` recover the microphone before surfacing a failed transcription.

## [1.6.2] - 2026-05-12

### Added

- Added mobile history ownership controls: export local transcript history as Markdown to the clipboard, delete individual transcripts, clear all history with confirmation, and see saved entry, audio-duration, and storage estimates in the History tab.

### Changed

- Aligned public docs, setup/onboarding copy, issue templates, and mobile guides with the project voice: local-first, concrete about runtime boundaries, and specific about the macOS, iOS, and Android surfaces.

### Fixed

- Brought the Android keyboard closer to the iOS keyboard surface: the app's Keyboard quick insert toggle now controls Android mode and punctuation shortcuts, and the Android keyboard includes Clean, Message, Notes, Prompt, punctuation, Space, New line, and Delete actions.
- Made mobile model-pack installs more resilient: Hugging Face snapshot manifests and model files now retry transient network, 408, 429, and 5xx failures before surfacing an install error, and downloaded files are still verified against the local manifest before a pack is marked ready.
- Added Flutter mobile analyze and widget-test coverage to CI, plus Dependabot coverage for the Flutter `pubspec.yaml`, so the iOS/Android surface is protected alongside Python and Swift.
- Made the service lifecycle setting real end-to-end: `[service].idle_unload_minutes` now loads from `config.toml`, appears in `wh config` and macOS Advanced settings, and macOS changes reschedule the running service without restart. The macOS app also now receives and exposes the English engine's `max_tokens`, and `wh config show` uses the current engine and speech defaults.
- Kept Apple Intelligence requirement handling consistent across setup, docs, CLI metadata, and the macOS UI: public surfaces now state macOS 26+ with Apple Intelligence enabled, and setup/doctor only install the optional SDK extra on supported systems.
- Tightened privacy wording in the package metadata and macOS onboarding/about panels so setup/model downloads are not implied to be network-free.
- Aligned the generated default TOML and full configuration reference, including service lifecycle settings, dictation commands, and Qwen3-ASR decoding tunables.
- Updated CI to Node 24-ready GitHub Actions and added weekly Dependabot coverage for workflow actions.
- Changed project licensing from MIT to PolyForm Noncommercial 1.0.0, with required notices preserving the Local Whisper name and copyright attribution.
- Pinned `pydantic` and `pydantic-core` together so Kokoro, misaki, and spaCy cannot install an ABI-mismatched core wheel that prevents TTS model loading.

## [1.6.1] - 2026-04-20

### Fixed

- **Fresh installs now get ffmpeg.** Parakeet-TDT (the default transcription engine since 1.5.0) shells out to `ffmpeg` for audio decoding, but `setup.sh` only installed `espeak-ng`. A clean machine would hit a cryptic "ffmpeg not installed" error on the first transcription. `setup.sh`, the Homebrew formula, and `wh doctor --fix` now install ffmpeg alongside espeak-ng.
- **Overlay pill is now visible over fullscreen apps.** The pill's window level was too low for an accessory app, so fullscreen windows sometimes occluded it; switching spaces was the only way to see the recording state. The overlay now sits at the screen-saver level while still keeping the menu bar accessible.
- **Overlay no longer drifts to the left edge on certain displays.** Positioning now picks the screen under the cursor (falling back to the main screen, then the first screen) and skips the move entirely if the chosen display reports a degenerate frame during sleep/wake or hot-plug. The one-off "pill jumped to the left side" glitch traced to `NSScreen.main` returning a secondary display on the logical left of the primary.

## [1.6.0] - 2026-04-20

### Added

- **Inline download progress bars.** Switching to an un-downloaded engine or turning on Text-to-Speech now shows a real progress bar with megabytes, total, and percent under the triggering section, driven by a byte count polled from the HF cache directory. No modal dialogs and no overlay takeover; the bar lives inside the card that started the download.
- **Merged "Speech-to-text model" panel.** Transcription settings now show one card per engine that acts as both the picker and the status readout. Active card is accent-tinted with an "In use" marker; inactive cards offer Use, Use & download, or trash in place. The previous separate engine picker has been retired. Per-engine tuning knobs render below the active card.
- **Eager Kokoro preload.** Flipping Text-to-Speech on immediately downloads the Kokoro voice model with visible progress instead of deferring to the first ⌥T press. First speak after enabling is instant.

### Fixed

- **Engine switching now works even when a model is not yet on disk.** The LaunchAgent plist no longer hard-pins `HF_HUB_OFFLINE=1`, and the running service clears any stale value on startup, so switching to a fresh engine mid-session downloads its weights. Previous versions failed with a generic "Switch failed" on the first attempt.
- **Text-to-Speech toggle no longer only flips the config.** Turning TTS off from the menu bar or Settings tears down the processor and unbinds ⌥T; turning it on now spins them up without a service restart. Toggle state in the UI matches reality.
- **Clearer error messages** when a download fails: offline / network failures surface as "needs internet" or "network error" instead of raw exception text.

## [1.5.0] - 2026-04-18

### Added

- **Parakeet-TDT v3 is the new default transcription engine.** NVIDIA's Parakeet-TDT-0.6B-v3 ships as the default because it is accurate, multilingual, and practical on Apple Silicon. It runs in-process via [parakeet-mlx](https://github.com/senstella/parakeet-mlx), supports English plus 24 European languages, and handles long audio through overlapping 120s chunks. Qwen3-ASR remains available for English-only workflows via `wh engine qwen3_asr`; WhisperKit remains available as a third option.
- **Parakeet settings panel** in Transcription shows model, chunking (`chunk_duration`, `overlap_duration`), decoding strategy (`greedy` / `beam`), beam tuning (`beam_size`, `length_penalty`, `patience`, `duration_reward`), timeout, and local-attention mode with adjustable context size.
- **`setup.sh`, `wh doctor`, and `wh update` are now engine-aware.** Only the currently-selected transcription engine's model is downloaded and warmed. Fresh installs pull Parakeet-TDT v3 (~600 MB). Switching to Qwen3-ASR later lazy-loads that model on the engine's first call; neither engine holds RAM when the other is active. Warm-up compiles the MLX graph so first inference is fast. It does not pin the model in memory.
- Dedicated warm-up sentinels at `~/.whisper/models/.parakeet_v3_warmed` and `~/.whisper/models/.qwen3_warmed` so re-running setup skips the one-time graph compile.

### Changed

- New installs default to `engine = "parakeet_v3"` in `config.toml`. Existing installs keep their current engine; switch anytime via Settings or `wh engine parakeet_v3`.
- Menu bar engine submenu now lists Parakeet-TDT v3 first, followed by Qwen3-ASR (English) and WhisperKit.
- **Text-to-Speech is opt-in.** Turn it on from the menu bar or Settings -> Voice; the first ⌥T then downloads the Kokoro-82M voice model (~170 MB) and loads the spaCy `en_core_web_sm` dictionary. `setup.sh`, `wh doctor`, and `wh update` skip the Kokoro model and spaCy dictionary while TTS is off and surface them as informational notes instead of failures. Run `./setup.sh` with TTS enabled to pre-fetch everything so the first speak is instant.

## [1.4.1] - 2026-04-18

### Fixed

- **Overlay no longer freezes mid-transcription.** The waveform stacked 28 overlapping animations per RMS sample, which could back up the SwiftUI render pipeline until the pill stopped animating entirely. RMS updates are now throttled to 30 Hz and drive a single animation transaction. The phase transition (recording → processing → done) no longer tears down the view subtree, so in-flight animations and state survive the handover cleanly.
- **Service can no longer stall on a slow overlay.** The IPC sender used `sendall()` with no total-time cap; if the Swift UI was briefly busy, the pipeline thread could block indefinitely on the socket. Writes now use `MSG_DONTWAIT` with a 5-second cap and drop snapshot updates rather than queue them under contention. A stalled consumer drops the connection and reconnects instead of freezing the service.
- **Transcription heartbeat.** Long transcriptions sent exactly one "Transcribing…" state update and then nothing until completion. A 2-second heartbeat now keeps the overlay and service visibly in sync for any recording length.

### Changed

- **Overlay shadow redesign.** The drop shadow is now a crisp capsule-shaped halo that matches the pill exactly and adapts to light/dark mode. Light mode uses a subtle 8% black halo; dark mode uses a stronger 28%. The previous shadow was too heavy on white backgrounds and read as rectangular instead of rounded.

## [1.4.0] - 2026-04-18

### Added

- **Settings auto-fetch**: opening Advanced Settings now probes Ollama and LM Studio immediately for their model lists and shows an Apple Intelligence availability row. No more manual "Fetch Models" tap before the Model picker populates. Per-URL caching prevents network storms on tab switching; changing a Check URL clears the cache and re-probes.
- **Crash-recovery pipeline**: the service writes a marker at `~/.whisper/processing.marker` before heavy work and clears it on completion. On boot the service replays any interrupted transcription in the background and surfaces a `Recovered transcription` notification. A forced restart, panic, or power loss no longer silently drops a recording.
- **Chunked long-session pipeline**: recordings longer than five minutes run through a dedicated pipeline that transcribes, grammar-corrects and persists each VAD segment to `~/.whisper/current_session.jsonl` before the next segment. If the service crashes mid-lecture, whatever chunks completed are committed as a `[Interrupted]`-tagged history entry on the next boot instead of vanishing.
- **Pipeline watchdog**: per-stage timeouts (transcribe 20 min, grammar 90 s, paste 8 s) prevent a single wedged backend from freezing the service. On a transcription timeout the engine is force-reloaded to clear any half-committed MLX/decoder state.
- **LaunchAgent self-healing**: the plist now uses `KeepAlive={SuccessfulExit=false}` with a 10-second `ThrottleInterval` and 30-second `ExitTimeOut`, plus a separate `service.err.log`. Crashes auto-restart; clean stops don't. Expected permission exits (mic permission denied) exit 0 so launchd does not hot-loop.
- **Sleep/wake resilience**: the Swift app observes `NSWorkspace.didWakeNotification` and sends a `resync_audio` IPC action on wake. The service also runs a 60-second audio-monitor heartbeat so a dead CoreAudio stream from sleep/wake or a mic swap is reaped and rebuilt without manual action.
- **Quieter-voice support**: VAD now adds a 210 ms trailing-edge hangover so soft word tails aren't clipped, and normalization adds an adaptive second-stage gain (up to +16 dB total, clip-guarded) for recordings that the primary 10 dB cap can't raise to a usable level.
- **Low-confidence transcription retry**: when Qwen3-ASR returns an empty result on a short clip, the engine retries once with `temperature=0.2`, `top_p=0.95` before returning "No speech"; this avoids the common case where greedy decoding gets stuck on valid audio.
- **Expanded `wh status`**: shows uptime, RSS, and any pending recovery work (interrupted transcriptions, partial long sessions) so you can see why the service did something at boot.
- **Voice dictation commands**: speak "new line", "new paragraph", "period", "comma", "question mark", "exclamation mark", "colon", "semicolon", "dash", "scratch that", and more, and Local Whisper replaces the phrase with the literal punctuation or whitespace. Runs before grammar correction so the grammar pass sees well-punctuated sentences. Toggle in `~/.whisper/config.toml` under `[dictation]`; add custom commands under `[dictation.commands]`.
- **`wh export`** writes the full transcription history to Markdown, plain text, or JSON in one command. Defaults: `~/Desktop/local-whisper-history.md`. Supports `--format`, `--out`, and `--limit`.
- **`wh stats`** prints local usage statistics: total sessions, total words and characters, average words per session, counts for today/7d/30d, first and last session timestamps, top words (stopwords filtered), and top replacement rules triggered.
- **`wh doctor --report [PATH]`** writes a shareable diagnostic report (macOS version, architecture, Python version, install method, service state, configured engine and backend, installed package versions, last 60 log lines). Safe to paste into a GitHub issue; never includes config contents, recorded audio, or transcription text.
- **`wh replace import <file>`** bulk-imports vocabulary rules from CSV, TSV, TOML-style (`"spoken" = "replacement"`), or arrow-style (`spoken -> replacement`) files. Duplicate keys in the input are surfaced in the summary.

### Fixed

- Toggling "Enable grammar correction" in Settings now loads or unloads the backend in-process instead of only writing the flag to config and leaving the model dangling.
- `⌥T` text-to-speech no longer clobbers the clipboard when it falls back to Cmd+C for text selection. The prior clipboard contents are saved and restored.
- Dead icon constants (`ICON_*`, `OVERLAY_WAVE_FRAMES`, `ANIM_INTERVAL_*`) and the dead `hide_dock_icon()` helper in `utils.py` removed. Asset imports no longer hard-crash the entire CLI if a single bundled PNG is missing.
- WhisperKit engine no longer accumulates `atexit` handlers across engine switches, and now fails fast if the server subprocess dies during startup instead of polling a dead PID for five minutes.
- Kokoro TTS model load is serialized through a dedicated lock so two callers cannot both pay the download cost in parallel on first use.
- Transcription engine and grammar backend validation in the config loader now derives valid values from the live registries. Registering a new engine or backend works with a single registry edit.
- `wh listen` now re-arms the pre-recording monitor stream when it finishes, so a subsequent hotkey capture still gets the configured pre-buffer.
- `wh update` aborts cleanly when `git pull` or `pip install` fails and prints the exact rollback command (`git reset --hard <sha>`) so the service never restarts against half-applied changes.
- `wh config show` piped into another command now exits non-zero when the config file is missing instead of silently succeeding.
- `wh uninstall` waits up to two seconds for graceful SIGTERM shutdown before escalating to SIGKILL, and surfaces the source-install venv path so you know exactly what remains to clean up.
- `wh doctor --fix` reports a real failure if `launchctl load` returns non-zero instead of printing "loaded" regardless.
- Ollama model list fetch in Advanced settings now uses a 5-second timeout so a stopped Ollama server no longer hangs the button indefinitely.
- About tab no longer force-unwraps credit URLs; a malformed string silently no-ops instead of crashing.
- `DeferredTextField`, `DeferredIntTextField`, and `DeferredTextEditor` now pick up external `config_snapshot` updates when the field is unfocused, so settings no longer appear stale after a backend or engine switch.
- `DeferredIntTextField` resets to the last committed value when you leave a non-parseable value in the field (previously it stayed diverged from the service indefinitely).
- `audio_processor._istft` uses an explicit `raise` instead of `assert` so its STFT overlap invariant holds under `python -O`.

### Changed

- Command socket protocol requests now use the `action` key (`{"action": "listen", ...}`) to match response framing and documentation. Both the CLI client and the service were updated in lockstep, so a normal `wh update` (which pulls code, upgrades deps, and restarts the service) moves both sides at once. Direct socket clients that used the previous `type` key must be updated.
- Apple Intelligence backend is now installed on macOS 15 and later (was gated on macOS 26+). The `.glassEffect` Swift UI still requires macOS 26.
- `./setup.sh` skips the Qwen3-ASR warm-up and the spaCy `en_core_web_sm` download when a sentinel or the already-installed module is detected, so re-running setup no longer repeats a two-minute warm-up or re-downloads models that are already present.
- Swift compiler warnings are surfaced to stderr on successful builds (previously they were deleted with the build log).

---

## [1.3.0] - 2026-02-27

### Added

- Auto-paste at cursor: when enabled in General settings (`auto_paste`), transcribed text is pasted directly at the active cursor position after transcription. Your clipboard is untouched. Disabled by default.
- Text to Speech: select text in any app and press ⌥T to hear it read aloud. Kokoro-82M synthesizes speech on-device after the model is downloaded.
- Multiple voice presets with prefix-encoded language and gender. Default voice: `af_sky`. Selectable from General settings.
- Overlay shows "Generating speech..." while the model synthesizes, then "Speaking..." once audio starts playing.
- Press ⌥T again, Esc, or start a recording to stop speech at any point, including during model generation.
- Kokoro TTS model downloaded automatically during `setup.sh` and stored in `~/.whisper/models/`. Removed cleanly by `wh uninstall`.

---

## [1.2.0] - 2026-02-26

### Changed

- Apple Intelligence backend runs on-device via Apple's official Foundation Models Python SDK (`apple-fm-sdk`).

---

## [1.1.0] - 2026-02-25

### Added

- Native SwiftUI interface targeting macOS 26 with Liquid Glass design throughout.
- Menu bar app with a full dropdown menu for grammar and engine selection, transcription history, and recordings.
- Floating overlay pill with glass effect showing recording duration, live audio levels, and processing status.
- Settings window with native macOS grouped forms across three tabs (General, Advanced, About).
- Real-time status updates in the menu bar and overlay during recording, processing, and transcription.
- Keyboard shortcuts in the menu bar: Cmd+R to retry, Cmd+Shift+C to copy last result, Cmd+, for settings, Cmd+Q to quit.
- Qwen3-ASR bf16 model (full precision) as the default transcription model.
- Language auto-detection for Qwen3-ASR.
- Model warm-up during setup so the first transcription starts without delay.
- Ollama model list fetched live in settings (pulls installed models automatically).
- Engine switching with automatic rollback: if the new engine fails to start, the previous engine stays active.
- Clear error message when WhisperKit CLI is not installed.

### Changed

- Default Qwen3-ASR model is the 1.7B-bf16 variant.
- WhisperKit is an optional engine. Install manually with `brew install whisperkit-cli` if needed.
- Text fields in settings save on Enter or focus loss instead of on every keystroke.
- Repetition penalty (1.2) added to Qwen3-ASR to reduce hallucination on short or silent recordings.

---

## [1.0.1] - 2026-02-24

### Added

- Qwen3-ASR is now the default transcription engine, running fully in-process with no server. It handles recordings up to 20 minutes natively.
- WhisperKit remains available as an alternative engine. Switch between engines via `wh engine <name>`, the Settings window, or by editing the config.
- Audio pre-processing pipeline applied before every transcription: voice activity detection, silence trimming, spectral noise reduction, and level normalization.
- Pre-recording buffer captures a short window of audio before the hotkey fires, so the first syllable is never clipped. Configurable via `pre_buffer` in config.
- Real-time audio level indicator in the recording overlay, color-coded by loudness.
- Engine selection and audio processing options exposed in the Settings window.
- History menu replaced with two dedicated submenus: Transcriptions shows the last 100 transcribed texts (newest first, click to copy), Recordings shows audio recordings (click to reveal in Finder). Both submenus rebuild lazily and include an "Open Folder" item.
- "Open Config File" button in Settings Advanced tab for quick access to config.toml.

### Changed

- Qwen3-ASR is the default transcription engine. New installs use it out of the box; the engine is configurable via config or Settings.
- Long recordings (over 28 seconds) are only split into segments when using WhisperKit. Qwen3-ASR handles them as a single pass.
- Completion notifications are now off by default.
- Settings window reorganized from 6 tabs to 3 (General, Advanced, About). Everyday options in General, advanced tuning in Advanced.
- Menu bar cleaned up: "Audio Files" renamed to "Recordings", "Backups" and "Config" items removed (redundant with in-app alternatives).
- Settings window now reliably opens over fullscreen apps.

---

## [1.0.0] - 2026-02-23

### Added

- Community files: Contributing guide, Code of Conduct, Security policy
- GitHub issue templates for bug reports and feature requests
- Pull request template
- GitHub config: Dependabot, CODEOWNERS, EditorConfig, FUNDING
- Writing rules for consistent documentation style
- Project metadata in `pyproject.toml` (author, URLs)

### Changed

- README rewritten with improved descriptions, requirements, and usage instructions
- Test fixtures updated to reflect new model naming conventions

---

### 2026-02-22

- In-process backend switching from the Grammar submenu (no restart needed)
- Settings window with 3 tabs (General, Advanced, About)
- `wh build` command for explicit Swift CLI rebuilds
- Notifications toggle in Settings
- macOS notifications on transcription success, failure, and errors
- Long text chunking via `max_chars` for large transcriptions across all backends
- One-step `setup.sh` with inline LaunchAgent install and WhisperKit model pre-compilation
- Hardened `setup.sh` with binary verification, accessibility re-verification, and fish shell hint
- About tab with version info, author, and credits (two-column row layout)
- Config writes now update only changed fields instead of rewriting the file
- Config writer appends missing keys instead of silently skipping them
- `overlay_opacity` added to restart-required settings

### 2026-02-21

- `wh` CLI service controller (`start`, `stop`, `restart`, `status`, `log`, `config`, `backend`, `uninstall`)
- LaunchAgent-based service deployment, replacing the `.app` bundle approach
- macOS Login Item support with single-instance lock
- Auto-start at login via LaunchAgent
- Accessibility permission prompt on startup if not granted
- `wh uninstall` for complete cleanup (service, LaunchAgent, config, logs, shell alias)
- Default Whisper model updated to `openai_whisper-large-v3-v20240930`
- Default Whisper language set to auto-detect
- Shell alias auto-added during setup
- Legacy Login Item and old LaunchAgent cleaned up on upgrade
- Fixed UTF-8 encoding on service log file

### 2026-02-18

- Microphone permission check with clear error on startup
- Silent audio detection to skip empty recordings

### 2026-01-30

- Global keyboard shortcuts for text transformation (Ctrl+Shift+G for proofread, Ctrl+Shift+R for rewrite, Ctrl+Shift+P for prompt engineer)
- CGEventTap-based keyboard interception with proper event suppression
- Extensible modes system for text transformations
- Accessibility-first text retrieval with clipboard fallback
- Consolidated prompt files into `modes.py`

### 2026-01-28

- Enhanced session management with error handling and retry logic

### 2026-01-22 to 2026-01-24

- Refactored entire codebase from "proofreading" to "grammar correction" terminology
- Switched grammar backends to proofreading-only mode (no creative rewriting)
- Updated default WhisperKit model to `large-v3-v20240930_626MB`
- Added transcription prompt parameter for professional guidance
- Fixed conversational prompt that was confusing Whisper transcription output

### 2025-12-23

- Refined grammar correction prompts for consistency across all backends
- Improved output formatting instructions

### 2025-12-21

- Initial commit
- WhisperKit-based local transcription (Apple Silicon, fully on-device)
- Apple Intelligence, Ollama, and LM Studio grammar backends
- Modular backend system with registry and factory pattern
- Menu bar interface with recording overlay
- Double-tap Right Option to record, single tap to stop
- Audio backup and session history to `~/.whisper/`
- Hallucination filter for common Whisper false outputs
- Configuration via `~/.whisper/config.toml`
