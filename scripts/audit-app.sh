#!/usr/bin/env bash
# Checks a built SpeakEverything.app for signing and packaging mistakes that would weaken it.
# Read-only: it never launches the app, so it can't trigger any permission prompt.
#
#   scripts/audit-app.sh [path/to/SpeakEverything.app]
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-$ROOT/build/SpeakEverything.app}"
EXE="$APP/Contents/MacOS/SpeakEverything"
PLIST="$APP/Contents/Info.plist"
ALLOWED_ENTITLEMENTS="com.apple.security.device.audio-input"

failures=0
pass() { echo "✓ $1"; }
fail() { echo "✗ $1" >&2; failures=$((failures + 1)); }

[[ -x "$EXE" ]] || { echo "No app at $APP (run make app first)" >&2; exit 1; }

if codesign --verify --deep --strict "$APP" 2>/dev/null; then pass "signature is valid"; else fail "signature is invalid"; fi

flags="$(codesign -dv "$APP" 2>&1 | sed -n 's/.*flags=\(0x[0-9a-f]*\).*/\1/p')"
if (( flags & 0x10000 )); then pass "hardened runtime is on"; else fail "hardened runtime is off (flags=$flags)"; fi

entitlements="$(codesign -d --entitlements - --xml "$APP" 2>/dev/null | plutil -convert json -o - - 2>/dev/null \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); print(" ".join(sorted(k for k,v in d.items() if v)))' 2>/dev/null)"
if [[ "$entitlements" == "$ALLOWED_ENTITLEMENTS" ]]; then
  pass "entitlements are exactly: $ALLOWED_ENTITLEMENTS"
else
  fail "unexpected entitlements: '${entitlements:-none}' (allowed: $ALLOWED_ENTITLEMENTS)"
fi

bad_rpaths="$(otool -l "$EXE" | awk '/LC_RPATH/ { getline; getline; print $2 }' \
  | grep -v -E '^(/usr/lib/swift|@loader_path|@executable_path/.*)$' || true)"
if [[ -z "$bad_rpaths" ]]; then pass "library search paths stay inside the app or the OS"; else fail "library search paths outside the app: $bad_rpaths"; fi

bad_libs="$(otool -L "$EXE" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/System/Library/|/usr/lib/)' || true)"
if [[ -z "$bad_libs" ]]; then pass "links only system libraries (whisper is built in)"; else fail "links non-system libraries: $bad_libs"; fi

embedded="$(find "$APP/Contents" \( -name '*.dylib' -o -name '*.framework' -o -name '*.bundle' \) 2>/dev/null)"
if [[ -z "$embedded" ]]; then pass "no separate libraries or plug-ins inside the app"; else fail "embedded code that could be swapped: $embedded"; fi

if plutil -extract NSAppTransportSecurity raw "$PLIST" >/dev/null 2>&1; then
  fail "Info.plist relaxes network security (NSAppTransportSecurity)"
else
  pass "no network-security exceptions in Info.plist"
fi
if [[ -n "$(plutil -extract NSMicrophoneUsageDescription raw "$PLIST" 2>/dev/null)" ]]; then pass "microphone explanation present"; else fail "NSMicrophoneUsageDescription missing"; fi

leftovers="$(strings -a "$EXE" | grep -E 'SPEAK_SNAPSHOT_DIR|SpeakTestSupport|FakeHotkeySource|SpeakEverythingTestHost' | sort -u || true)"
if [[ -z "$leftovers" ]]; then pass "no test or screenshot code in the shipped app"; else fail "test-only code in the app: $leftovers"; fi

if (( failures > 0 )); then
  echo "$failures check(s) failed" >&2
  exit 1
fi
echo "App audit passed"
