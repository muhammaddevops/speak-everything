#!/usr/bin/env bash
# Downloads the official prebuilt whisper.cpp XCFramework (MIT) and verifies its checksum.
# whisper.cpp provides both the Whisper and the Parakeet speech engines used by SpeakEverything.
set -euo pipefail

VERSION="b5454"
SHA256="e57f8c48933000acabc13bb913fbe82805d483a2deff692cc6738836bd92393b"
URL="https://github.com/ggml-org/whisper.cpp/releases/download/${VERSION}/whisper-${VERSION}-xcframework.zip"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor"
STAMP="$VENDOR/.whisper-version"

if [[ -d "$VENDOR/whisper.xcframework" && -f "$STAMP" && "$(cat "$STAMP")" == "$VERSION" ]]; then
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "Downloading whisper.cpp ${VERSION} XCFramework…"
curl -fL --retry 3 -o "$TMP/whisper.zip" "$URL"
echo "${SHA256}  $TMP/whisper.zip" | shasum -a 256 -c -

unzip -q "$TMP/whisper.zip" -d "$TMP/out"
rm -rf "$VENDOR/whisper.xcframework"
mkdir -p "$VENDOR"
mv "$TMP/out/build-apple/whisper.xcframework" "$VENDOR/whisper.xcframework"
echo "$VERSION" > "$STAMP"
echo "whisper.xcframework ready in Vendor/"
