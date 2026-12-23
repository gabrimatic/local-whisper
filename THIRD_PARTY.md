# Third-party work

Local Whisper is written by Soroush Yousefpour. It uses the libraries, speech models, and typeface below. They belong to their authors, keep their own licenses, and are not covered by the [Local Whisper license](LICENSE).

The app and the Python package contain only my own code, plus the typeface. Homebrew, `uv`, and the app itself download everything else from its original publisher.

## Inside the app

| Work | By | License |
| --- | --- | --- |
| [IBM Plex Sans](https://github.com/IBM/plex) | IBM | SIL Open Font License 1.1, in the app as `Fonts/OFL.txt` |

## Libraries on the Mac

| Library | License |
| --- | --- |
| [mlx](https://github.com/ml-explore/mlx), [mlx-audio](https://github.com/Blaizzy/mlx-audio) | MIT |
| [parakeet-mlx](https://github.com/senstella/parakeet-mlx) | Apache-2.0 |
| [transformers](https://github.com/huggingface/transformers), [huggingface-hub](https://github.com/huggingface/huggingface_hub) | Apache-2.0 |
| [ptts](https://pypi.org/project/ptts/) | MIT or Apache-2.0 |
| [misaki](https://github.com/hexgrad/misaki) | Apache-2.0 |
| [spaCy](https://spacy.io) | MIT |
| [apple-fm-sdk](https://github.com/apple/python-apple-fm-sdk) | Apache-2.0 |
| [numpy](https://numpy.org), [soundfile](https://github.com/bastibe/python-soundfile) | BSD-3-Clause and others |
| [sounddevice](https://github.com/spatialaudio/python-sounddevice), [pydantic](https://github.com/pydantic/pydantic), [PyObjC](https://github.com/ronaldoussoren/pyobjc) | MIT |
| [requests](https://github.com/psf/requests) | Apache-2.0 |
| [pynput](https://github.com/moses-palmer/pynput) | LGPL-3.0 |
| [num2words](https://github.com/savoirfairelinux/num2words) | LGPL |
| [phonemizer-fork](https://pypi.org/project/phonemizer-fork/), [eSpeak NG](https://github.com/espeak-ng/espeak-ng) | GPL-3.0 |
| [FFmpeg](https://ffmpeg.org) | LGPL and GPL, a separate program |

These bring in more packages. The full list, with the exact version of each, is [uv.lock](uv.lock).

## Speech models

Downloaded only when you choose them.

| Model | By | License |
| --- | --- | --- |
| [Parakeet-TDT v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3) | NVIDIA | CC-BY-4.0 |
| [Qwen3-ASR](https://github.com/QwenLM/Qwen3-ASR) | Qwen Team, Alibaba Cloud | Apache-2.0 |
| [Whisper large-v3 turbo](https://github.com/openai/whisper) | OpenAI | MIT |
| [Fluid Speech Pro](https://huggingface.co/FluidVoice-Labs/fluid-speech-pro-mlx) | FluidVoice, on NVIDIA Parakeet TDT 0.6B v3 and Moondream Parakeet Ultra | CC-BY-4.0 |
| [Cohere Transcribe 2.0](https://huggingface.co/mlx-community/cohere-transcribe-2.0-8bit) and Nano | Cohere | Apache-2.0 |
| [Nemotron Unified 0.6B](https://huggingface.co/mlx-community/nemotron-labs-unified-asr-0.6b-8bit) | NVIDIA | OpenMDW-1.1 |
| [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) | hexgrad | Apache-2.0 |
| [WhisperKit models](https://huggingface.co/argmaxinc/whisperkit-coreml) | Argmax, on OpenAI Whisper | MIT |
| [Phonon 31M](https://huggingface.co/gradium/phonon-31m-en) | Gradium | Apache-2.0 |
| [Ming-3.0 TTS 0.5B](https://huggingface.co/mlx-community/Ming-3.0-tts-0.5B-bf16) | inclusionAI | MIT |

## Phone apps

| Library | License |
| --- | --- |
| [Flutter](https://github.com/flutter/flutter) with crypto, material_ui, path_provider, and shared_preferences | BSD-3-Clause |
| [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) | Apache-2.0 |
| [WhisperKit](https://github.com/argmaxinc/WhisperKit) | MIT |

## Trademarks

"Whisper" is a trademark of OpenAI. "Apple Intelligence" is a trademark of Apple Inc. "WhisperKit" is a trademark of Argmax, Inc. "Qwen" is a trademark of Alibaba Cloud. "Parakeet" and "NeMo" are trademarks of NVIDIA Corporation. "Ollama" and "LM Studio" are trademarks of their respective owners.

Local Whisper is not affiliated with, endorsed by, or sponsored by any of them. The names are used only to say what works with what.
