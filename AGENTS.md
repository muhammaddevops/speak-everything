# Notes for AI assistants

## Installing SpeakEverything for someone

When someone asks you to install SpeakEverything on their Mac, assume they aren't a developer. Run the Terminal commands for them, explain each step in plain words, and stop whenever they have to click or type something themselves. It takes 15–30 minutes, mostly downloads.

1. **Check the Mac.** `sw_vers -productVersion` must be 14 or later; if it's older, stop and tell them. `uname -m` should be `arm64` (Apple Silicon). An Intel Mac works, but slower.
2. **Apple's command-line tools.** If `xcode-select -p` fails, run `xcode-select --install`. A macOS window appears: ask them to click Install and agree to the licence, then wait until it finishes (5–15 minutes) before going on. Nothing else is needed: no Homebrew and no full Xcode. If cmake isn't installed, the build downloads a fixed version of CMake from Kitware and checks its SHA-256.
3. **Get the code.** Clone it into a folder they're happy with (their home folder is fine), then go into it:
   ```bash
   git clone https://github.com/muhammaddevops/speak-everything.git
   cd speak-everything
   ```
4. **Build and install.** Run `make install`. It builds the app (a few minutes the first time), copies it to /Applications and opens it. If their account can't write to /Applications, use `make install INSTALL_DIR="$HOME/Applications"` instead. If the build fails, show them the last lines of the error and stop. Never work around a failed checksum.
5. **The setup window.** Tell them what to do, and let them do it:
   - Click **Allow** for the microphone.
   - Click **Open Settings** and switch on SpeakEverything under Privacy & Security › Accessibility. macOS may ask for their password or Touch ID; that's theirs to enter.
   - Wait for the speech model to download (669 MB).
   - If they keep fn as the dictation key, set System Settings › Keyboard › "Press 🌐 key to" to "Do Nothing".
6. **Try it.** Ask them to click in the *Try it* box, hold fn, speak, and let go.

While you do this:
- Never type a password, click Allow, or switch on a permission for them. Don't run `sudo` or `tccutil`, and don't change any security setting.
- Don't set `SIGN_IDENTITY` or touch the keychain. The build signs the app ad hoc on purpose, which never asks for keychain access.
- **Updating later:** run `git pull && make install` in the same folder. macOS then treats it as a new app, so they switch Accessibility on again.
- **Removing it:** quit it from the menu bar icon, then delete SpeakEverything.app from Applications. Its models and history are in `~/Library/Application Support/SpeakEverything`, and its log is `~/Library/Logs/SpeakEverything.log`.

## Working on the code

See *Development* in README.md, and docs/TESTING.md. No automated test may show a macOS permission prompt; `make test` and `scripts/check-no-prompt-symbols.sh` enforce that.
