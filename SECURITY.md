# Security

SpeakEverything holds two powerful macOS permissions:
- **Microphone.**
- **Accessibility.** It lets the app see every key press on the Mac and type into any app.

That makes it worth attacking even though it never talks to the internet. This page describes what it protects, how, and what it can't.

## What it protects

- **What you say:** audio, transcripts and history.
- **Your clipboard,** which SpeakEverything borrows for a second to paste.
- **The permissions themselves.** Another program must not be able to borrow them.

## Who it protects against

- **Other software running as you, without those permissions,** trying to borrow them or read what you dictated.
- **A tampered download:** a speech model, the whisper.cpp source, or the CMake the build downloads when cmake isn't installed.
- **Whatever answers at the AI polish address.**
- **Someone speaking near your microphone** while you dictate, trying to steer the AI polish.
- **Accidents:** the wrong app in front, a forgotten hands-free session, a slow app.

Out of scope: anyone with admin rights or physical access to an unlocked Mac.

## How

| Risk | Protection | Checked by |
| --- | --- | --- |
| Code injected into the app inherits its permissions (`DYLD_INSERT_LIBRARIES`, a swapped library) | Hardened runtime with library validation. whisper.cpp is linked in statically, so there is no separate library to swap. Library search paths stay inside the app or the OS. The only entitlement is microphone input. | `scripts/audit-app.sh`, the injection test in `scripts/test-app.sh` |
| A tampered speech model reaches the C++ model parser | Models are pinned to a fixed Hugging Face commit. Their SHA-256 is checked after download and before every load. | `ModelIntegrityTests`, `ModelLoadingTests`, `ModelDownloadTests`, `test-app.sh` |
| A tampered whisper.cpp source | The source tarball's SHA-256 is pinned in `scripts/build-whisper.sh` | the build itself |
| A tampered CMake download | Its SHA-256, from Kitware's published list, is pinned in `scripts/build-whisper.sh`; a mismatch stops the build and nothing is kept | the build itself |
| Dictations leave the Mac | Transcription is on-device. AI polish only talks to this Mac (localhost, 127.0.0.1, ::1) unless you switch on "Send dictations to another machine" for that address. No redirects, a 64 KB reply cap and an overall deadline. | `PolishTransportTests`, `PrivacyCanaryTests` |
| Dictations sync to your other devices | The temporary clipboard entry is marked this-Mac-only and transient | `ClipboardTests` (Universal Clipboard itself: manual checklist) |
| A slow app pastes your previous clipboard (perhaps a password) | The dictation is offered on the clipboard rather than written, so the app knows when the target app reads it. Your old clipboard goes back only after that read, and never if nothing reads it within 10 s. Password-manager entries (`ConcealedType`) are never restored. Remote desktops get longer to read the paste. | `ClipboardTests` |
| Text goes into the wrong app | Pasted only into the app you started dictating in. Otherwise it's copied with a notice. Hitting the 10-minute limit copies instead of pasting. | `DictationFlowTests` |
| Spoken words steer the AI into writing something else | The AI output check rejects replies with control characters, shell syntax or command names that weren't said, links not built from spoken words, or more than a few new words. You then get the plain transcript. | `TextSafetyTests` (10 hostile replies, 10 normal clean-ups) |
| A paste runs commands in a terminal | Control characters and escape codes are stripped from every transcript. Pastes into terminal apps never contain a line break. | `TextSafetyTests`, `TextPropertyTests`, `DictationFlowTests` |
| Transcripts in logs or settings | The log records lengths and timings only, never server error text. | `PrivacyCanaryTests` |
| Other users reading your history | History folder 0700, history and log files 0600 | `HistoryTests`, `PrivacyCanaryTests` |
| Screenshots showing real dictations | Screenshot mode exists only in the test host, with sample data | `audit-app.sh` |
| Typing lag across the Mac | The keyboard tap runs on its own thread | `DictationFlowTests` |

## Known limits

- **Ad-hoc signing.** The app isn't signed with an Apple Developer ID, so macOS treats every rebuild as a new app, and you switch Accessibility on again after rebuilding. Ad-hoc signing never touches your keychain.
- **Local AI servers have no authentication.** If AI polish is on and Ollama isn't running, another program could listen on its port, receive your dictations and send back text to paste. The output check limits what that text can be, but it can't stop the program reading what you said. Leave AI polish off unless your server is running.
- **whisper.cpp aborts on some damaged model files** (a truncated file, or a valid header followed by zeros). The app never passes it such a file, because the checksum check comes first. `test-app.sh` reports this on every run.
- **Plain HTTP to another machine.** Whether macOS allows it depends on the address and macOS version. If you switch on "Send dictations to another machine" for an `http://` address, assume everything you dictate crosses the network unencrypted.
- **Anything already running as you can read your files,** including history. File permissions only keep out other user accounts. Turn history off in Settings › History if that matters to you.

## Reporting a problem

Please report security issues privately through GitHub's "Report a vulnerability" (Security tab), not in a public issue. Include steps to reproduce if you can.
