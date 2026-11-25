# Testing SpeakEverything

**One rule covers all automated tests: they never show a macOS prompt.**
- No microphone, keyboard tap, synthetic keystrokes, Accessibility API or keychain.
- No real clipboard: tests use a private pasteboard.
- No real network: requests go to an in-process stub.
- They never rebuild or launch your copy of the app.

Everything that could prompt lives in the `SpeakSystem` module, which test targets never link. `scripts/check-no-prompt-symbols.sh` proves it on every run: it fails if any test binary imports such an API.

```bash
make test-all       # everything, with a pass/fail summary (about a minute and a half)
```

## The layers

| Command | What it covers | Where it runs |
| --- | --- | --- |
| `make test` | Layers 1–2 (seconds): unit, property and component tests | your Mac and CI |
| `make test-security` | Layer 0 (under a minute): the no-prompt symbol check, the app audit on a separate build in `build/audit`, gitleaks and shellcheck | your Mac and CI |
| `make test-app` | Layer 3 (about a minute): launch tests in the test host with a real model | your Mac |
| `make test-speech` | Layer 4 (about 30 s): accuracy and speed of every installed model against the saved baselines | your Mac |

What `make test` checks:
- **Text clean-up and paste safety,** with 2,000 seeded random inputs.
- **The AI output check** against 10 hostile replies and 10 normal clean-ups.
- **The hotkey state machine** over all 497,664 five-event key sequences.
- **Dictation scenarios** on a virtual clock: app switches, time limit, Esc, overlaps, a missed key-up.
- **Clipboard restore,** model checksums, download and AI polish network behaviour, and history storage.
- **The privacy canary:** a dictated phrase may appear only in history.

What `make test-app` checks:
- clean quit with no crash report;
- flat memory over many dictations;
- injection blocked;
- a tampered model refused.

**Test host.** Layer 3 runs `SpeakEverythingTestHost`. It's the real app logic with fake system services, temporary data, no menu bar item and no bundle identifier. It's signed like the app (hardened runtime, same entitlements) and driven over stdin. It is never shipped. It also renders the README screenshots, with sample data:

```bash
swift build -c release --product SpeakEverythingTestHost
.build/release/SpeakEverythingTestHost --snapshots docs/images
```

**Speech clips.** Layer 4 uses 25 clips in `Tests/Fixtures/speech`, generated once by `scripts/make-fixtures.sh` with macOS's built-in voices:
- 12 English: US, UK, Australian, Irish and Indian voices;
- French, German, Spanish, Italian, Portuguese, Dutch, Polish, Arabic, Turkish and Hindi;
- silence, hiss and hum.

Each model is judged only on languages it supports. After an intended change in accuracy, record new baselines with `scripts/speech-eval.sh --update-baseline`.

Baselines (M4 Pro, macOS 27):

| Model | Word error rate | Speed |
| --- | --- | --- |
| Parakeet TDT v3 | 3.2% | ~85× realtime |
| Whisper Large v3 Turbo | 3.9% | ~8× realtime |
| Whisper Base (English) | 4.7% | ~97× realtime |

Most of the errors come from one clip, where "three thirty" is written as "3.30". Fed raw silence or hum, Whisper Large writes "you". The app's voice detector stops those clips before the model, which is why the eval runs the app's own steps.

## CI

`.github/workflows/ci.yml` runs on pushes and pull requests that change code:
- **Linux** (cheap): the pure `SpeakText` tests, gitleaks over the whole history, and shellcheck.
- **macOS** (billed at 10× on private repos): build, layers 1–2, the no-prompt check and the app audit.
- **Sanitizers:** a separate macOS job runs the tests under Thread Sanitizer and Address Sanitizer every Monday, or on demand (Actions › CI › Run workflow).
- **Not in CI:** no speech models are downloaded, so layers 3 and 4 run only on your Mac.

The sanitizers run only in CI. On macOS 27 with Xcode 26.3, the OS refuses to load the sanitizer runtimes ("Sanitizer load violates platform policy").

## Manual checklist (about 10 minutes, before a release)

These need real permissions, so no automated test can cover them. If you can, do them in a spare macOS user account, so resetting permissions never touches yours.

1. Rebuild with `make app` and open the app. Allow the microphone, and switch on Accessibility when asked.
2. **fn:** hold to dictate, tap to switch input source, double-tap for hands-free and tap again to finish. Press Esc during a dictation: nothing is typed.
3. **Paste into:** Notes, Mail, Slack, Chrome, VS Code, Terminal (no line breaks, nothing runs by itself), a password field, and a remote-desktop window.
4. **Wrong app:** start dictating in Notes and switch to another app before it finishes. It shows "Copied, not pasted", and the text is on the clipboard.
5. **Images:** copy an image, dictate, then paste. The image comes back.
6. **Universal Clipboard:** with your iPhone nearby and Handoff on, dictate. Nothing shows up on the iPhone's clipboard.
7. **Passwords:** copy a password from your password manager, dictate, then paste. The password is gone from the clipboard, not pasted back.
8. **Typing lag:** type quickly while the Mac is busy (for example during a build). There's no lag from SpeakEverything.
9. **AirPods:** dictate with AirPods as the microphone, then with the built-in microphone.
10. **AI polish (if used):** with the address set to a LAN machine over `http://`, polish is refused until "Send dictations to another machine" is on.
11. **Quit** from the menu bar. No "quit unexpectedly" dialog, and no new `SpeakEverything-*.ips` in `~/Library/Logs/DiagnosticReports`.
