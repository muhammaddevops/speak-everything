#!/usr/bin/env bash
# Launch tests: runs the real app logic in the test host (fake system services, temporary data,
# no bundle identifier) with a real speech model. Never uses the microphone, the keyboard tap,
# the real clipboard or any permission, so it can't show a prompt.
#
#   scripts/test-app.sh               quick (50 dictations for the memory check)
#   DICTATIONS=200 scripts/test-app.sh
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
FIXTURES="$ROOT/Tests/Fixtures/speech"
DICTATIONS="${DICTATIONS:-50}"
REPORTS="$HOME/Library/Logs/DiagnosticReports"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

failures=0
pass() { echo "✓ $1"; }
fail() { echo "✗ $1" >&2; failures=$((failures + 1)); }
warn() { echo "! $1"; }

"$ROOT/scripts/build-whisper.sh"
swift build -c release --product SpeakEverythingTestHost >/dev/null && swift build -c release --product speak-cli >/dev/null || exit 1
BIN="$(swift build -c release --show-bin-path)"

# Sign the test host exactly like the app: hardened runtime, the app's entitlements, ad-hoc.
HOST="$WORK/hardened/SpeakEverythingTestHost"
PLAIN="$WORK/plain/SpeakEverythingTestHost"
mkdir -p "$WORK/hardened" "$WORK/plain"
cp "$BIN/SpeakEverythingTestHost" "$HOST"
cp "$BIN/SpeakEverythingTestHost" "$PLAIN"
codesign --force --sign - --options runtime --entitlements "$ROOT/Resources/SpeakEverything.entitlements" "$HOST" 2>/dev/null
codesign --force --sign - "$PLAIN" 2>/dev/null

if ! ls "$HOME/Library/Application Support/SpeakEverything/Models/"*parakeet* >/dev/null 2>&1; then
  echo "The Parakeet model isn't installed; download it in SpeakEverything first." >&2
  exit 1
fi

new_crashes() { # since-marker-file name-pattern
  find "$REPORTS" -newer "$1" -name "$2*" 2>/dev/null
}

# 1. Dictate, then quit through the normal path: exit code 0 and no crash report.
touch "$WORK/marker"
out="$(printf 'dictate %s\nwindows\nquit\n' "$FIXTURES/en-standup.wav" | "$HOST" 2>&1)"; code=$?
sleep 5
if [[ $code -eq 0 ]]; then pass "quits cleanly after a dictation (exit 0)"; else fail "exit code $code on quit"; fi
crashes="$(new_crashes "$WORK/marker" SpeakEverythingTestHost)"
if [[ -z "$crashes" ]]; then pass "no crash report"; else fail "crash report: $crashes"; fi
if grep -qx 'WINDOWS 0' <<<"$out"; then pass "never draws on your screen (no windows)"; else fail "made windows: $(grep '^WINDOWS' <<<"$out")"; fi
if grep -q -i '^PASTED .*stand.up meeting' <<<"$out"; then pass "pasted: $(grep '^PASTED' <<<"$out" | cut -c8-)"; else fail "wrong or no paste: $out"; fi

# 2. Memory over many dictations.
{
  printf 'dictate %s\n' "$FIXTURES/en-fox.wav"
  for _ in $(seq 1 10); do printf 'dictate %s\n' "$FIXTURES/en-fox.wav"; done
  printf 'memory\n'
  for _ in $(seq 1 "$DICTATIONS"); do printf 'dictate %s\n' "$FIXTURES/en-fox.wav"; done
  printf 'memory\nquit\n'
} | "$HOST" > "$WORK/memory.out" 2>&1
read -r first last < <(grep '^MEMORY' "$WORK/memory.out" | awk '{print $2}' | tr '\n' ' ')
pasted="$(grep -c '^OUTCOME pasted' "$WORK/memory.out")"
growth=$(( (last - first) / 1048576 ))
if [[ "$pasted" -eq $((DICTATIONS + 11)) && $growth -lt 30 ]]; then
  pass "$DICTATIONS more dictations: memory $(( first / 1048576 )) → $(( last / 1048576 )) MB"
else
  fail "memory grew by $growth MB over $DICTATIONS dictations ($pasted pasted)"
fi

# 3. Code injection: blocked in the hardened build; the unhardened copy shows the test works.
cat > "$WORK/inject.c" <<'C'
#include <stdio.h>
__attribute__((constructor)) static void hello(void) { fprintf(stderr, "INJECTED-LIBRARY-LOADED\n"); }
C
clang -dynamiclib -o "$WORK/inject.dylib" "$WORK/inject.c" && codesign -f -s - "$WORK/inject.dylib" 2>/dev/null
hardened="$(printf 'quit\n' | DYLD_INSERT_LIBRARIES="$WORK/inject.dylib" "$HOST" 2>&1)"
plain="$(printf 'quit\n' | DYLD_INSERT_LIBRARIES="$WORK/inject.dylib" "$PLAIN" 2>&1)"
if grep -q INJECTED <<<"$plain"; then
  if grep -q INJECTED <<<"$hardened"; then fail "an injected library ran inside the hardened build"; else pass "injected library blocked by the hardened runtime"; fi
else
  fail "injection check isn't working: the unhardened copy didn't load the library either"
fi

# 4. A replaced model file of the right size is refused, and the app still quits cleanly.
mkdir -p "$WORK/models"
python3 - "$WORK/models/ggml-parakeet-tdt-0.6b-v3-q8_0.bin" <<'PY'
import sys
with open(sys.argv[1], "wb") as f:
    f.write(b"GGUF" + b"\xff" * 4096)
    f.truncate(668757119)
PY
touch "$WORK/marker"
out="$(printf 'dictate %s\nquit\n' "$FIXTURES/en-fox.wav" | "$HOST" --models-dir "$WORK/models" 2>&1)"; code=$?
sleep 3
if grep -q '^OUTCOME nothing Transcription failed' <<<"$out" && [[ $code -eq 0 && -z "$(new_crashes "$WORK/marker" SpeakEverythingTestHost)" ]]; then
  pass "a tampered model is refused before loading"
else
  fail "tampered model: exit $code, output: $out"
fi

# 5. Damaged model files straight into whisper.cpp's loader (bypassing the checksum check):
#    informational, because the app never gets this far with a file that fails its checksum.
REAL="$HOME/Library/Application Support/SpeakEverything/Models/ggml-parakeet-tdt-0.6b-v3-q8_0.bin"
head -c 1048576 "$REAL" > "$WORK/truncated.bin"
head -c 65536 /dev/urandom > "$WORK/random.bin"
{ head -c 256 "$REAL"; head -c 1048576 /dev/zero; } > "$WORK/header-then-zeros.bin"
for damaged in truncated random header-then-zeros; do
  result="$("$BIN/speak-cli" load --model parakeet-tdt-0.6b-v3-q8_0 --file "$WORK/$damaged.bin" 2>/dev/null)"; code=$?
  if [[ $code -eq 0 ]]; then
    pass "whisper.cpp handles a $damaged model file: $result"
  else
    warn "whisper.cpp crashes on a $damaged model file (exit $code). The app refuses such files by checksum before this point."
  fi
done

# 6. speak-cli exits cleanly too (same model teardown as the app). Wait for macOS to finish
#    writing any crash reports from step 5 first.
sleep 6
touch "$WORK/marker"
"$BIN/speak-cli" transcribe "$FIXTURES/en-fox.wav" >/dev/null 2>&1; code=$?
sleep 3
if [[ $code -eq 0 && -z "$(new_crashes "$WORK/marker" speak-cli)" ]]; then pass "speak-cli exits cleanly"; else fail "speak-cli exit $code"; fi

if (( failures > 0 )); then echo "$failures launch test(s) failed" >&2; exit 1; fi
echo "Launch tests passed"
