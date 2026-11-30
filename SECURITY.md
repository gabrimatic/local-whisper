# Security Policy

## Privacy by Design

Privacy is a core constraint, not a feature toggle.

- **Audio and transcript processing stays on your Mac by default.** Recording, transcription, grammar correction, and text-to-speech run on-device or on this Mac out of the box.
- **Audio leaves the Mac only when you choose it.** The remote transcription engine is the only path that can send audio off the Mac. It is never the default and never an automatic fallback, and it uploads recordings only after you set up a server that is not on the Mac and select the engine.
- **Grammar servers go where you point them.** Ollama and LM Studio use this Mac by default. If you set an address on another machine, transcript text goes there: `http://` for private-network addresses, `https://` for internet hosts.
- **Setup can use the network.** Setup, model downloads, `wh update`, and `wh doctor --fix` can fetch packages, models, or repository updates.
- **No telemetry or analytics.** Local Whisper does not send usage analytics and needs no account.
- **Recordings stay on disk.** Recordings save to `~/.whisper/`. The app uploads a recording only to the remote server you selected.
- **Local service boundaries.** WhisperKit uses localhost port 50060 when selected, Ollama uses 11434, and LM Studio uses 1234 by default.
- **Mobile apps follow the same rule.** Model packs and history stay in the app's private storage and out of backups. Audio leaves the phone only through a remote server you set up, after you confirm the first use of an internet server.

## Permissions

macOS needs two permissions:

| Permission | Why | Scope |
|------------|-----|-------|
| **Microphone** | Record voice for transcription | Active only during recording |
| **Accessibility** | Detect global hotkey and keyboard shortcuts | Monitors key events for hotkey, TTS shortcut, and text shortcuts |

macOS can also ask for Local Network access when the app checks a grammar or transcription server you set up on your network. The app does not access contacts, location, camera, or other system resources.

## Trust Boundaries

| Boundary | Trust Level | Notes |
|----------|-------------|-------|
| Your audio | Trusted | Captured locally, stays on the Mac unless the remote engine is selected |
| Parakeet-TDT v3 | Trusted | Runs in-process through MLX |
| Qwen3-ASR | Trusted | Runs in-process through MLX |
| Model library | Trusted | Runs in-process through MLX (`mlx-audio`) |
| WhisperKit server | Trusted | Runs on localhost if selected; this Mac only |
| Remote server | Chosen by you | Receives each recording while selected. `https://` required on the internet, no redirects, certificate checks always on |
| Remote server API key | Trusted | macOS login Keychain, one entry per server; never in config, logs, or command lines |
| Kokoro TTS | Trusted | In-process MLX after model download |
| Grammar backends | Trusted | On-device or this Mac by default; another machine only at an address you set |
| Config file (`~/.whisper/config.toml`) | Trusted | Local filesystem |
| Backup directory (`~/.whisper/`) | Trusted | Local, owner-readable only |

Without the remote engine and with grammar on this Mac, runtime audio and transcript processing has no network trust boundary. Install, update, and model download paths can contact package, model, or repository hosts.

## Audio Lifecycle

1. Recording is captured to a temporary WAV file in `~/.whisper/`
2. Audio is passed to the transcription engine (Parakeet-TDT v3 in-process by default, Qwen3-ASR or the Model library in-process, Apple SpeechTranscriber on-device, WhisperKit on localhost, or, only when you select it, the remote server you set up)
3. Local Whisper sends transcription text to the selected grammar backend when grammar is enabled
4. Local Whisper copies the result to clipboard or pastes at the cursor when auto-paste is enabled
5. Audio is retained in `~/.whisper/` for backup

By default, audio and transcript text stay on this Mac. Audio leaves it only through the remote engine you select; transcript text leaves it only when you point Ollama or LM Studio at another machine.

## Vulnerability Reporting

Report vulnerabilities privately:

1. **Do not open a public issue.** Vulnerabilities stay private until a fix ships.
2. Use [GitHub's private vulnerability reporting](https://github.com/gabrimatic/local-whisper/security/advisories/new) to submit.
3. Include:
   - Steps to reproduce
   - Demonstrated impact
   - Suggested fix (if any)

Reports without reproduction steps or demonstrated impact are deprioritized.

Expect acknowledgment within 48 hours.

## Out of Scope

These are not considered vulnerabilities:

- Issues requiring physical access to the machine
- Issues that require you to grant Accessibility or Microphone permission to a malicious process
- Prompt injection via grammar backend responses (the app copies text to clipboard; it does not execute it)

## Supported Versions

| Version | Supported |
|---------|-----------|
| 1.12.x  | Yes       |
| 1.11.x  | Security fixes only |
| Older   | No        |
