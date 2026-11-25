# Third-party notices

SpeakEverything itself is MIT-licensed. It uses the following open-source software and open-weight models. None of them are bundled in this repository: the whisper.cpp source is downloaded at build time by `scripts/build-whisper.sh` (checksum-verified) and compiled into the app binary, and models are downloaded by the app on request.

| Component | Use | License | Source |
| --- | --- | --- | --- |
| whisper.cpp / ggml (release b5454) | Speech recognition runtime (Whisper and Parakeet, Metal) | MIT | https://github.com/ggml-org/whisper.cpp |
| NVIDIA Parakeet TDT 0.6B v3 (ggml conversion) | Default speech model | CC-BY-4.0 | https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3, https://huggingface.co/ggml-org/parakeet-GGUF |
| OpenAI Whisper (ggml conversions) | Optional speech models | MIT | https://github.com/openai/whisper, https://huggingface.co/ggerganov/whisper.cpp |
| Ollama | Optional local LLM server for AI polish | MIT | https://github.com/ollama/ollama |

Parakeet TDT 0.6B v3 is licensed under CC-BY-4.0. Attribution: NVIDIA, "parakeet-tdt-0.6b-v3".
