# SpeakEverything

**Hold a key, speak, let go: your words appear wherever you're typing.**
Free, open-source, private dictation for macOS that works in every app: Slack, Mail, Notes, ChatGPT, VS Code, Terminal, your browser, anything with a cursor.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/overlay-listening-dark.png">
    <img src="docs/images/overlay-listening.png" width="340" alt="Listening overlay">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/overlay-processing-dark.png">
    <img src="docs/images/overlay-processing.png" width="340" alt="Transcribing overlay">
  </picture>
</p>

Inspired by [Willow](https://willowvoice.com/), but 100% open source and 100% on-device. Speech recognition runs on your Mac's GPU with [whisper.cpp](https://github.com/ggml-org/whisper.cpp), so nothing you say leaves your computer, there's no account and no subscription, and it works offline.

## Features

- **Push-to-talk anywhere:** hold <kbd>fn</kbd> (or another modifier key you choose), speak, release. The text is inserted at the cursor of the app you're using.
- **Hands-free mode:** double-tap the key to keep listening without holding it; tap again to finish. <kbd>Esc</kbd> cancels.
- **Very fast:** NVIDIA Parakeet TDT v3 transcribes 11 s of speech in under 0.1 s and a 26 s paragraph in about 0.23 s on an M4 Pro. Whisper Large v3 Turbo covers 99 languages.
- **Clean output:** punctuation and capitalisation from the model; filler words (um, uh, erm) removed; spacing fixed automatically when you dictate into the middle of a sentence.
- **Optional AI polish:** run a local open-source LLM through [Ollama](https://ollama.com) or any OpenAI-compatible server (llama.cpp, vLLM…) to fix grammar, apply self-corrections ("at 3, no, 4pm" → "at 4pm"), format spoken lists and match the tone of the app you're in (chat vs. email vs. code editor).
- **Your words:** custom vocabulary (names, jargon) and replacements ("my email" → `me@example.com`).
- **Multilingual:** Parakeet auto-detects English and 24 European languages; Whisper handles 99 languages including Arabic, Urdu, Hindi, Turkish, Chinese and Japanese.
- **Polite to your clipboard:** your clipboard is restored once the app you're typing into has taken the dictation, and clipboard managers are told to ignore the temporary entry.
- **History:** recent dictations are kept on your Mac (can be turned off) and the last one can be re-pasted from the menu bar.

## Install

Requirements: macOS 14 Sonoma or later (Apple Silicon recommended) and Apple's command-line tools (`xcode-select --install`). That's all: no Homebrew and no full Xcode.

### With an AI assistant (no coding needed)

If you use [Claude Code](https://claude.com/claude-code), or another AI assistant that can use your Mac's Terminal, give it this:

> Install SpeakEverything on my Mac from https://github.com/muhammaddevops/speak-everything. Follow the steps in its AGENTS.md, and tell me whenever I need to click or type something.

It downloads and builds the app for you. You click Install when macOS offers its command-line tools, and you switch on the permissions in the setup window yourself. Allow 15–30 minutes, mostly downloads.

### By hand

```bash
git clone https://github.com/muhammaddevops/speak-everything.git
cd speak-everything
make install        # builds SpeakEverything.app, copies it to /Applications and opens it
```

`make app` builds `build/SpeakEverything.app` without installing it. The build downloads the whisper.cpp source from GitHub, checks its SHA-256 and builds it into the app. If you don't have cmake, it also downloads a fixed version of CMake from Kitware, checks its SHA-256 and keeps it in `Vendor/`. To update, run `git pull && make install` in the same folder.

### First run

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/onboarding-dark.png">
  <img src="docs/images/onboarding.png" width="520" align="right" alt="Setup window">
</picture>

The setup window walks you through:

1. **Microphone:** SpeakEverything only listens while the key is held.
2. **Accessibility:** needed to notice the dictation key in other apps and to paste into them. Switch on *SpeakEverything* under System Settings › Privacy & Security › Accessibility.
3. **Speech model:** downloads Parakeet TDT v3 (669 MB) from Hugging Face, once.
4. **Your key:** if you use <kbd>fn</kbd>, set System Settings › Keyboard › **"Press 🌐 key to" → "Do Nothing"**. Otherwise macOS opens the emoji picker or switches keyboard language each time you let go.

Then click in the *Try it* box, hold the key and talk.

<br clear="right">

## Using it

| Do this | To |
| --- | --- |
| Hold <kbd>fn</kbd>, speak, release | Dictate into the focused app |
| Double-tap <kbd>fn</kbd> | Start hands-free dictation (🔒 in the pill); tap <kbd>fn</kbd> again to finish |
| <kbd>Esc</kbd> while dictating | Cancel; nothing is typed |
| Menu bar › Paste Last Transcript | Insert your previous dictation again |

You can switch to "tap to start, tap to stop" mode and choose a different key (right ⌥, right ⌘, right ⌃, right ⇧…) in Settings › General.

## Speech models

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-models-dark.png">
  <img src="docs/images/settings-models.png" width="460" align="right" alt="Models settings">
</picture>

| Model | Size | Languages | Speed (M4 Pro) |
| --- | --- | --- | --- |
| **Parakeet TDT 0.6B v3** (default) | 669 MB | English + 24 European, auto-detected | 11 s audio → 87 ms |
| Whisper Large v3 Turbo | 574 MB | 99 languages, custom vocabulary | 11 s audio → ~0.5 s |
| Whisper Small (English) | 190 MB | English | fast |
| Whisper Base (English) | 60 MB | English | 11 s audio → 62 ms |

Models are stored in `~/Library/Application Support/SpeakEverything/Models` and can be downloaded, switched and deleted in Settings › Models or from the menu bar.

<br clear="right">

## AI polish (optional)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-writing-dark.png">
  <img src="docs/images/settings-writing.png" width="460" align="right" alt="Writing settings">
</picture>

The built-in clean-up is instant and deterministic. To go further, the same way Willow does, connect a local LLM:

```bash
brew install ollama
ollama serve &           # or open the Ollama app
ollama pull qwen3:4b     # small and fast; qwen3:8b or gemma3 also work well
```

Then turn on Settings › Writing › **Polish dictation with a local AI model** and press *Test with a sample*. Polish only talks to a server on this Mac; to use one on another machine you have to switch on *Send dictations to another machine* for that address. A warm 8B model adds about 0.5 s on an M4 Pro, and SpeakEverything loads it in the background as soon as you start talking. If the server is unreachable, or the model answers your text instead of cleaning it up, the plain transcript is used.

<br clear="right">

## Privacy

- Audio is captured only while you dictate and is never written to disk.
- Transcription happens on your Mac. The only network requests are model downloads from Hugging Face (pinned to a fixed version and checked against their SHA-256) and, if you enable it, your own local LLM server. Another machine is never contacted unless you allow it.
- The text is pasted only into the app you started dictating in; if you switch apps meanwhile it is copied instead. The temporary clipboard entry stays off Universal Clipboard, and a copied password is never put back on the clipboard.
- History lives in `~/Library/Application Support/SpeakEverything/history.json` and can be turned off or cleared in Settings › History.
- The log (`~/Library/Logs/SpeakEverything.log`) records timings and errors, never what you said. History and log are readable only by your user account.
- The app is signed with the hardened runtime and whisper.cpp is built in, so other programs can't inject code into it to borrow its microphone and keyboard permissions. See [SECURITY.md](SECURITY.md) for the threat model and its limits.

## Troubleshooting

- **Nothing happens when I hold the key.** Check the menu bar icon menu: it says what's missing. After rebuilding the app, macOS treats it as a new program, so the old Accessibility entry no longer applies. At launch the app removes that entry and asks again: switch SpeakEverything on in Privacy & Security › Accessibility. If it still won't take, reset it by hand, relaunch the app and switch it on again:
  ```bash
  tccutil reset Accessibility io.github.muhammaddevops.speakeverything
  ```
- **The emoji picker or input-source switcher pops up.** Set "Press 🌐 key to" to "Do Nothing" (see *First run*), or pick another key.
- **Apple's own Dictation starts as well.** Change or disable its shortcut in System Settings › Keyboard › Dictation.
- **AirPods sound bad while dictating.** Bluetooth headsets switch to call quality while their mic is in use. Choose the built-in microphone in Settings › General.
- **"Copied, not pasted".** You switched apps before the text was ready, or a hands-free dictation reached the 10-minute limit, so the text was put on the clipboard instead of typed into whatever was in front. Press ⌘V where you want it.
- **Wrong language.** Parakeet supports English and European languages only. For anything else, switch to Whisper Large v3 Turbo and optionally set the spoken language in Settings › Models.

## Command-line tool

`speak-cli` runs the same pipeline on audio files, which is handy for benchmarking models:

```bash
make cli
.build/release/speak-cli models
.build/release/speak-cli transcribe recording.m4a
.build/release/speak-cli transcribe --model whisper-large-v3-turbo-q5_0 --language ar voice-note.wav
.build/release/speak-cli transcribe --polish qwen3:8b memo.wav
.build/release/speak-cli bench sample.wav
```

## Development

```text
Sources/
  SpeakText/          pure logic: clean-up, paste safety, hotkey state machine, AI prompt and output check
  SpeakCore/          speech engines (whisper.cpp), audio processing, model catalog and checksums, AI polish client
  SpeakApp/           the app's logic and UI; reaches macOS only through the protocols in SystemServices.swift
  SpeakSystem/        the real keyboard tap, microphone, ⌘V, Accessibility reads and permission requests
  SpeakEverything/    the app: wires SpeakSystem into SpeakApp
  SpeakTestSupport/   fakes, a manual clock, a scripted engine and a network stub for tests
  SpeakEverythingTestHost/  test-only stand-in for the app (never shipped)
  speak-cli/          command-line tool
Tests/                SpeakTextTests, SpeakCoreTests, SpeakAppTests, Fixtures/speech
scripts/              build-whisper.sh, build-app.sh, audit-app.sh, check-no-prompt-symbols.sh,
                      test-app.sh, speech-eval.sh, make-fixtures.sh, make-icon.swift
```

```bash
make test-all                 # every test layer, with a summary (see docs/TESTING.md)
make test                     # unit, property and component tests (seconds)
make run                      # build and launch from build/
SPEAK_VERBOSE=1 …             # show whisper.cpp / ggml logs
```

No automated test shows a permission prompt or touches your copy of the app; [docs/TESTING.md](docs/TESTING.md) explains the layers and has a manual checklist for what only real permissions can test.

Rebuilt apps are ad-hoc signed, which never touches your keychain, so macOS asks for Accessibility again after each rebuild. `SIGN_IDENTITY="Developer ID Application: …" make app` keeps the permission, but codesign then needs that identity's key from your keychain.

## How it works

1. A Quartz event tap watches modifier keys system-wide (it never records what you type).
2. While the key is held, and for 0.3 s after you let go so a last word isn't cut, `AVAudioEngine` captures the microphone and resamples it to 16 kHz mono.
3. On release, a voice detector trims silence and skips empty recordings, which would make Whisper "hallucinate". It judges speech against the room's own background noise, so a quiet voice on a built-in microphone still counts. Quieter stretches are evened out, then the loaded model transcribes on the GPU via Metal.
4. The text is cleaned up, optionally polished by a local LLM (whose reply is rejected if it adds words, commands or links you didn't say), stripped of control characters, spaced to fit the text around the cursor (read through the Accessibility API) and pasted with a synthetic ⌘V into the app you started in. In terminals line breaks become spaces, so nothing runs by itself. Your clipboard is restored once that app has read the dictation, so a busy app can never paste your old clipboard instead.

## License

SpeakEverything is released under the [MIT License](LICENSE). It builds on whisper.cpp/ggml (MIT), NVIDIA Parakeet TDT 0.6B v3 (CC-BY-4.0) and OpenAI Whisper (MIT). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
