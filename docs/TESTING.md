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
- nothing drawn on your screen (the test host makes no windows);
- flat memory over many dictations;
- injection blocked;
- a tampered model refused.

**Test host.** Layer 3 runs `SpeakEverythingTestHost`. It's the real app logic with fake system services, temporary data, no menu bar item, no windows (not even the pill) and no bundle identifier. It's signed like the app (hardened runtime, same entitlements) and driven over stdin. It is never shipped. It also renders the README screenshots with sample data, each in light mode (`name.png`) and dark mode (`name-dark.png`). Copy the ones the README uses into `docs/images`:

```bash
swift build -c release --product SpeakEverythingTestHost
.build/release/SpeakEverythingTestHost --snapshots /tmp/speak-snapshots
```

**Speech clips.** Layer 4 uses 51 clips in `Tests/Fixtures/speech`, generated once by `scripts/make-fixtures.sh` with macOS's built-in voices:
- 12 English: US, UK, Australian, Irish and Indian voices;
- French, German, Spanish, Italian, Portuguese, Dutch, Polish, Arabic, Turkish and Hindi;
- silence, hiss and hum;
- **quiet microphone,** made from the clips above by `scripts/derive-quiet-fixtures.py`:
  - 12 voices 30–36 dB quieter over room noise, as a laptop's built-in microphone hears you from arm's length;
  - 4 recordings of two sentences, the second 12 dB quieter (trailing off);
  - room noise with keyboard clicks, and with breathing, which must give no text;
- **push-to-talk,** 8 clips at the levels measured on a MacBook Pro's built-in microphone: talking for nearly the whole recording, the room's echo between words, a softer last word, and the key let go just after it.

Each model is judged only on languages it supports. After an intended change in accuracy, record new baselines with `scripts/speech-eval.sh --update-baseline`.

Baselines (M4 Pro, macOS 27):

| Model | Word error rate | Quiet-microphone clips | Push-to-talk clips | Speed |
| --- | --- | --- | --- | --- |
| Parakeet TDT v3 | 2.2% | 1.5% | 1.3% | ~83× realtime |
| Whisper Large v3 Turbo | 2.2% | 0.5% | 1.3% | ~8× realtime |
| Whisper Base (English) | 6.4% | 8.5% | 5.6% | ~90× realtime |

Most of the errors on normal clips come from one clip, where "three thirty" is written as "3.30". On the push-to-talk clips, the only error for the two big models is the name "Ngozi". Whisper Base also misses the quietest sentence in one of the trailing-off clips and mishears "Edinburgh" in the echoing room: that's the smallest model's limit.

Before the voice detector was fixed, most of the quiet-microphone clips came out empty ("No speech detected") or cut short: 13 of 18 with Parakeet. It had a fixed minimum level of −42 dBFS, louder than a built-in microphone often hears a voice. It now judges speech against the room's own background noise. Clicks must last at least 90 ms to count as speech, so keyboard clicks never do.

The first version of that fix measured the room as the quietest 10% of the recording. In push-to-talk you talk for nearly the whole recording, so that was really the echo between your words, 12 dB under your voice, and a softer last word was cut: 4 of the 8 push-to-talk clips lost their ending. The room is now the quietest 90 ms, and the trimming bridges the short gaps between words. The microphone also listens for 0.3 s after the key is let go, since people often let go while still saying the last word.

Fed silence, hum or breathing, Whisper Large writes "you", or a subtitle credit such as "ご視聴ありがとうございました". The voice detector stops most of these before the model, and the clean-up drops the rest. That's why the eval runs the app's own steps.

**Microphone levels in the log.** Every dictation logs its levels, for example `kept 0.2–7.8 s, voice −22 dBFS, background −63 dBFS`: the part of the recording given to the model, how loud your voice was and how loud the room was. They are numbers only, never what you said. If dictations come out empty or cut short, these say whether the microphone heard you and what was cut.

## CI

`.github/workflows/ci.yml`:
Every job runs on each push to `main` and each pull request, about 2 minutes in all. GitHub's standard runners are free for public repositories. Actions › CI › Run workflow (or `gh workflow run ci.yml`) runs them on demand.
- **Linux:** the pure `SpeakText` tests, gitleaks over the whole history, and shellcheck.
- **macOS:** build, layers 1–2, the no-prompt check and the app audit, and the tests under Thread Sanitizer and Address Sanitizer. `make test-all` on your Mac covers the same ground, except the sanitizers.
- **Not in CI:** no speech models are downloaded, so layers 3 and 4 run only on your Mac.

The sanitizers run only in CI. On macOS 27 with Xcode 26.3, the OS refuses to load the sanitizer runtimes ("Sanitizer load violates platform policy").

## Manual checklist (about 10 minutes, before a release)

These need real permissions, so no automated test can cover them. If you can, do them in a spare macOS user account, so resetting permissions never touches yours.

1. Rebuild with `make app` and open the app. Allow the microphone, and switch on Accessibility when asked.
2. **fn:** hold to dictate, tap to switch input source, double-tap for hands-free and tap again to finish. Press Esc during a dictation: nothing is typed.
3. **Full screen:** put an app in full screen (Safari, say) and hold fn. The pill shows over it.
4. **Last word:** say a sentence that ends softly and let go of the key right as you finish. All of it is typed.
5. **Paste into:** Notes, Mail, Slack, Chrome, VS Code, Terminal (no line breaks, nothing runs by itself), a password field, and a remote-desktop window.
6. **Wrong app:** start dictating in Notes and switch to another app before it finishes. It shows "Copied, not pasted", and the text is on the clipboard.
7. **Images:** copy an image, dictate, then paste. The image comes back.
8. **Universal Clipboard:** with your iPhone nearby and Handoff on, dictate. Nothing shows up on the iPhone's clipboard.
9. **Passwords:** copy a password from your password manager, dictate, then paste. The password is gone from the clipboard, not pasted back.
10. **Typing lag:** type quickly while the Mac is busy (for example during a build). There's no lag from SpeakEverything.
11. **AirPods:** dictate with AirPods as the microphone, then with the built-in microphone.
12. **AI polish (if used):** with the address set to a LAN machine over `http://`, polish is refused until "Send dictations to another machine" is on.
13. **Quit** from the menu bar. No "quit unexpectedly" dialog, and no new `SpeakEverything-*.ips` in `~/Library/Logs/DiagnosticReports`.
