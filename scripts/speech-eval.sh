#!/usr/bin/env bash
# Real-speech tests: runs every installed speech model over Tests/Fixtures/speech and compares
# accuracy (word error rate) and speed with the saved baselines. Runs on your Mac only: the
# models are 60–670 MB. Never uses the microphone.
#
#   scripts/speech-eval.sh                    compare with the baselines
#   scripts/speech-eval.sh --update-baseline  record new baselines (after an intended change)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
FIXTURES="$ROOT/Tests/Fixtures/speech"
OUT="$ROOT/build/speech-eval"
UPDATE=0
[[ "${1:-}" == "--update-baseline" ]] && UPDATE=1
mkdir -p "$OUT"

"$ROOT/scripts/build-whisper.sh"
swift build -c release --product speak-cli >/dev/null
CLI="$(swift build -c release --show-bin-path)/speak-cli"

models="$("$CLI" models | awk '$0 ~ / installed / && $0 !~ /not installed/ {print $1}')"
[[ -n "$models" ]] || { echo "No speech models installed; download one in SpeakEverything first." >&2; exit 1; }

status=0
for model in $models; do
  result="$OUT/$model.json"
  "$CLI" eval "$FIXTURES/manifest.tsv" --model "$model" > "$result" 2>"$OUT/$model.log"
  baseline="$FIXTURES/baseline-$model.json"
  if (( UPDATE )); then
    cp "$result" "$baseline"
    echo "Recorded baseline for $model"
    continue
  fi
  python3 - "$result" "$baseline" <<'PY' || status=1
import json, os, sys
result = json.load(open(sys.argv[1]))
model = result["model"]
problems = []
for clip in result["clips"]:
    if clip["language"] == "none" and clip["hypothesis"].strip():
        problems.append(f'{clip["file"]}: made up "{clip["hypothesis"]}" from no speech')
line = f'{model}: word error rate {result["wer"]:.1%}, {1 / max(result["realtimeFactor"], 1e-9):.0f}x realtime'
if os.path.exists(sys.argv[2]):
    base = json.load(open(sys.argv[2]))
    if result["wer"] > base["wer"] + 0.02:
        problems.append(f'accuracy got worse: {result["wer"]:.1%} vs baseline {base["wer"]:.1%}')
    before = {c["file"]: c for c in base["clips"]}
    for clip in result["clips"]:
        old = before.get(clip["file"])
        if old and clip["wer"] > old["wer"] + 0.25:
            problems.append(f'{clip["file"]}: "{clip["hypothesis"]}" (WER {clip["wer"]:.0%}, was {old["wer"]:.0%})')
    if result["realtimeFactor"] > max(base["realtimeFactor"] * 2, 0.01):
        problems.append(f'slower: {result["realtimeFactor"]:.3f} s per audio second vs baseline {base["realtimeFactor"]:.3f}')
    line += f' (baseline {base["wer"]:.1%})'
else:
    line += " (no baseline yet: run with --update-baseline)"
print(("✗ " if problems else "✓ ") + line)
for p in problems:
    print("    " + p)
sys.exit(1 if problems else 0)
PY
done
exit $status
