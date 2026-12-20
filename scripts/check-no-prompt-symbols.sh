#!/usr/bin/env bash
# Fails if a test binary could show a macOS permission prompt or touch the keychain.
#
# Everything that can prompt lives in the SpeakSystem module, and test targets never link it.
# This proves it: it lists the symbols each test binary imports and fails on any API that asks
# for Accessibility, Input Monitoring, the microphone or the keychain. It also checks the real
# app binary *does* import them, so a broken check can't pass silently.
#
#   scripts/check-no-prompt-symbols.sh [--config debug|release]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIG="debug"
[[ "${1:-}" == "--config" ]] && CONFIG="$2"

# Symbols (or ObjC classes) that can lead to a prompt or keychain access.
FORBIDDEN='(_CGEventPost|_CGEventTapCreate|_CGRequestListenEventAccess|_CGPreflightListenEventAccess|_AXIsProcessTrusted|_AXUIElementCreateSystemWide|_AXUIElementCopyAttributeValue|_SecItem[A-Za-z]*|_SecKeychain[A-Za-z]*|_OBJC_CLASS_\$_AVCaptureDevice|_OBJC_CLASS_\$_AVAudioEngine|_OBJC_CLASS_\$_SMAppService)$'

"$ROOT/scripts/build-whisper.sh"
swift build -c "$CONFIG" --build-tests >/dev/null
swift build -c "$CONFIG" --product SpeakEverything >/dev/null
BIN="$(swift build -c "$CONFIG" --show-bin-path)"

imports() { nm -u "$1" 2>/dev/null | awk '{print $NF}' | grep -E "$FORBIDDEN" | sort -u || true; }
mentions_tccutil() { strings -a "$1" | grep -q "/usr/bin/tccutil"; }

status=0
check_clean() {
  local name="$1" binary="$2"
  [[ -f "$binary" ]] || { echo "✗ $name: not found at $binary" >&2; status=1; return; }
  local found
  found="$(imports "$binary")"
  if [[ -n "$found" ]] || mentions_tccutil "$binary"; then
    echo "✗ $name can reach APIs that show permission prompts:" >&2
    [[ -n "$found" ]] && echo "$found" | sed 's/^/    /' >&2
    mentions_tccutil "$binary" && echo "    /usr/bin/tccutil" >&2
    status=1
  else
    echo "✓ $name imports nothing that can prompt"
  fi
}

# Older SwiftPM builds one bundle for all the tests; Swift 6.4's build system one per test target.
# Either way our modules are linked in statically, so each bundle's imports include theirs.
checked=0
for bundle in "$BIN"/*.xctest; do
  [[ -d "$bundle" ]] || continue
  name="$(basename "$bundle" .xctest)"
  check_clean "$name" "$bundle/Contents/MacOS/$name"
  checked=$((checked + 1))
done
[[ $checked -gt 0 ]] || { echo "✗ no test bundles found in $BIN" >&2; status=1; }
swift build -c "$CONFIG" --product SpeakEverythingTestHost >/dev/null
check_clean "test host" "$BIN/SpeakEverythingTestHost"

# Sanity check: the real app must show up as using these APIs.
if [[ -z "$(imports "$BIN/SpeakEverything")" ]]; then
  echo "✗ the check found nothing in the real app either, so it isn't working" >&2
  status=1
else
  echo "✓ check is live: the real app imports $(imports "$BIN/SpeakEverything" | wc -l | tr -d ' ') prompting APIs, as expected"
fi
exit $status
