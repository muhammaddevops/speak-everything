#!/usr/bin/env bash
# Builds build/SpeakEverything.app from source.
#
#   scripts/build-app.sh                 # release build, ad-hoc signed
#   SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh
#
# Ad-hoc signing never touches your keychain. macOS ties the Accessibility permission to the
# exact binary, though, so after rebuilding you need to switch SpeakEverything on again in
# System Settings › Privacy & Security › Accessibility (the app replaces its old entry and asks
# at launch). A real signing identity keeps the permission across rebuilds, but codesign then
# needs that identity's key from your keychain, and macOS asks for your keychain password each
# time unless you've allowed codesign to use it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIG="${CONFIG:-release}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
ARCH="$(uname -m)"
APP="$ROOT/build/SpeakEverything.app"

"$ROOT/scripts/fetch-whisper.sh"

echo "Compiling ($CONFIG, $ARCH)…"
swift build -c "$CONFIG" --product SpeakEverything
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

echo "Assembling build/SpeakEverything.app…"
if [[ -d "$ROOT/build/SpeakEverything.app" ]]; then
  rm -r "$ROOT/build/SpeakEverything.app"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
cp "$BIN/SpeakEverything" "$APP/Contents/MacOS/SpeakEverything"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
ditto "$ROOT/Vendor/whisper.xcframework/macos-arm64_x86_64/whisper.framework" \
      "$APP/Contents/Frameworks/whisper.framework"

# Keep only the architecture we built for (halves the framework size).
FW_BIN="$APP/Contents/Frameworks/whisper.framework/Versions/A/whisper"
if [[ "$(lipo -archs "$FW_BIN")" != "$ARCH" ]]; then
  lipo -thin "$ARCH" "$FW_BIN" -output "$FW_BIN.thin"
  mv "$FW_BIN.thin" "$FW_BIN"
fi

# Let the executable find the embedded framework.
if ! otool -l "$APP/Contents/MacOS/SpeakEverything" | grep -q "@executable_path/../Frameworks"; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/SpeakEverything"
fi

echo "Signing (identity: $SIGN_IDENTITY)…"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP/Contents/Frameworks/whisper.framework"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$APP"
codesign --verify --deep --strict "$APP"

echo "Built build/SpeakEverything.app ($(du -sh "$APP" | cut -f1))"
