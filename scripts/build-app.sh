#!/usr/bin/env bash
# Builds build/SpeakEverything.app from source.
#
#   scripts/build-app.sh                 # release build, ad-hoc signed
#   SIGN_IDENTITY="Developer ID Application: …" scripts/build-app.sh
#
# The app is signed with the hardened runtime, which stops other programs injecting code into
# it (DYLD_INSERT_LIBRARIES, swapped libraries) and borrowing its Accessibility and Microphone
# permissions. whisper.cpp is linked in statically for the same reason.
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
APP="${APP_PATH:-$ROOT/build/SpeakEverything.app}"
ENTITLEMENTS="$ROOT/Resources/SpeakEverything.entitlements"

# CI never signs with a real identity: that would need a keychain.
if [[ -n "${CI:-}" && "$SIGN_IDENTITY" != "-" ]]; then
  echo "Refusing to sign with an identity in CI; use ad-hoc signing (SIGN_IDENTITY=-)." >&2
  exit 1
fi

"$ROOT/scripts/build-whisper.sh"

echo "Compiling ($CONFIG, $ARCH)…"
swift build -c "$CONFIG" --product SpeakEverything
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

echo "Assembling $(basename "$APP")…"
if [[ -d "$APP" ]]; then
  rm -r "$APP"
fi
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
EXE="$APP/Contents/MacOS/SpeakEverything"
cp "$BIN/SpeakEverything" "$EXE"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Library search paths that point outside the app (for example into the Xcode toolchain the app
# was built with) are places someone could plant a library. Keep only the OS Swift runtime and
# paths inside the bundle.
while read -r rpath; do
  case "$rpath" in
    /usr/lib/swift|@executable_path/*|@loader_path|@loader_path/*) ;;
    *) install_name_tool -delete_rpath "$rpath" "$EXE" ;;
  esac
done < <(otool -l "$EXE" | awk '/LC_RPATH/ { getline; getline; print $2 }')

echo "Signing (identity: $SIGN_IDENTITY, hardened runtime)…"
codesign --force --sign "$SIGN_IDENTITY" --timestamp=none --options runtime \
  --entitlements "$ENTITLEMENTS" "$APP"
codesign --verify --deep --strict "$APP"

echo "Built $(basename "$APP") ($(du -sh "$APP" | cut -f1))"
