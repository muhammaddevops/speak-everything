#!/usr/bin/env bash
# Builds whisper.cpp (MIT) from source as one static library and packages it as
# Vendor/whisper.xcframework. whisper.cpp provides both the Whisper and the Parakeet engines.
#
# It is linked statically on purpose. A separate framework file inside the app could be swapped
# for other code, which would then run with the app's Accessibility and Microphone permissions,
# and an ad-hoc signed framework can't pass the hardened runtime's library validation.
#
# Needs the Xcode command-line tools. It uses your cmake if you have one; otherwise it downloads
# CMake from Kitware's GitHub releases (a fixed version, checked against its SHA-256) into Vendor/.
set -euo pipefail

VERSION="b5454"
SHA256="9aa617f410d9c7f0dae952eb2b77eafdcfb310c2d622cca1f83633fd89a213bc"
URL="https://github.com/ggml-org/whisper.cpp/archive/refs/tags/${VERSION}.tar.gz"
ARCH="$(uname -m)"
DEPLOYMENT_TARGET="14.0"
CMAKE_VERSION="4.5.1"
CMAKE_SHA256="e1fb288543e4eb2a410e385ecebc64323bda51f0205782f2b094ccd5d572ca2d"  # Kitware's cmake-4.5.1-SHA-256.txt

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR="$ROOT/Vendor"
STAMP="$VENDOR/.whisper-version"
WANT="${VERSION}-static-${ARCH}"

if [[ -d "$VENDOR/whisper.xcframework" && -f "$STAMP" && "$(cat "$STAMP")" == "$WANT" ]]; then
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# Your own cmake if you have one, or a copy of CMake kept in Vendor/ (no Homebrew needed).
CMAKE="$(command -v cmake || true)"
if [[ -z "$CMAKE" ]]; then
  CMAKE="$VENDOR/cmake-$CMAKE_VERSION/CMake.app/Contents/bin/cmake"
  if [[ ! -x "$CMAKE" ]]; then
    echo "cmake isn't installed, so downloading CMake ${CMAKE_VERSION} from Kitware (about 90 MB)…"
    curl -fsSL --retry 3 -o "$TMP/cmake.tar.gz" \
      "https://github.com/Kitware/CMake/releases/download/v${CMAKE_VERSION}/cmake-${CMAKE_VERSION}-macos-universal.tar.gz"
    if ! echo "${CMAKE_SHA256}  $TMP/cmake.tar.gz" | shasum -a 256 -c - >/dev/null; then
      echo "The CMake download doesn't match its checksum, so it wasn't used." >&2
      exit 1
    fi
    rm -rf "$VENDOR/cmake-$CMAKE_VERSION"
    mkdir -p "$VENDOR/cmake-$CMAKE_VERSION"
    tar -xzf "$TMP/cmake.tar.gz" -C "$VENDOR/cmake-$CMAKE_VERSION" --strip-components 1
    rm "$TMP/cmake.tar.gz"
  fi
fi

echo "Downloading whisper.cpp ${VERSION} source…"
curl -fsSL --retry 3 -o "$TMP/src.tar.gz" "$URL"
echo "${SHA256}  $TMP/src.tar.gz" | shasum -a 256 -c - >/dev/null
tar -xzf "$TMP/src.tar.gz" -C "$TMP"
SRC="$TMP/whisper.cpp-${VERSION}"

# Same options as upstream's build-xcframework.sh, minus the step that turns the static
# libraries into a shared framework.
echo "Building whisper.cpp ${VERSION} (${ARCH}, static)…"
if ! "$CMAKE" -S "$SRC" -B "$TMP/build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_OSX_ARCHITECTURES="$ARCH" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
    -DBUILD_SHARED_LIBS=OFF \
    -DWHISPER_BUILD_EXAMPLES=OFF \
    -DWHISPER_BUILD_TESTS=OFF \
    -DWHISPER_BUILD_SERVER=OFF \
    -DGGML_METAL=ON \
    -DGGML_METAL_EMBED_LIBRARY=ON \
    -DGGML_METAL_USE_BF16=ON \
    -DGGML_BLAS_DEFAULT=ON \
    -DGGML_NATIVE=OFF \
    -DGGML_OPENMP=OFF >"$TMP/configure.log" 2>&1; then
  tail -40 "$TMP/configure.log" >&2
  exit 1
fi
if ! "$CMAKE" --build "$TMP/build" --config Release -j "$(sysctl -n hw.ncpu)" >"$TMP/build.log" 2>&1; then
  tail -40 "$TMP/build.log" >&2
  exit 1
fi

libtool -static -no_warning_for_no_symbols -o "$TMP/libwhisper.a" \
  "$TMP/build/src/libwhisper.a" \
  "$TMP/build/src/libparakeet.a" \
  "$TMP/build/ggml/src/libggml.a" \
  "$TMP/build/ggml/src/libggml-base.a" \
  "$TMP/build/ggml/src/libggml-cpu.a" \
  "$TMP/build/ggml/src/ggml-metal/libggml-metal.a" \
  "$TMP/build/ggml/src/ggml-blas/libggml-blas.a"

HEADERS="$TMP/headers"
mkdir -p "$HEADERS"
cp "$SRC/include/whisper.h" "$SRC/include/parakeet.h" "$HEADERS/"
for h in ggml.h ggml-alloc.h ggml-backend.h ggml-metal.h ggml-cpu.h ggml-blas.h gguf.h; do
  cp "$SRC/ggml/include/$h" "$HEADERS/"
done
cat > "$HEADERS/module.modulemap" <<'EOF'
module whisper {
    header "whisper.h"
    header "parakeet.h"
    header "ggml.h"
    header "ggml-alloc.h"
    header "ggml-backend.h"
    header "ggml-metal.h"
    header "ggml-cpu.h"
    header "ggml-blas.h"
    header "gguf.h"

    link "c++"
    link framework "Accelerate"
    link framework "Metal"
    link framework "Foundation"

    export *
}
EOF

# Package as an XCFramework by hand (what `xcodebuild -create-xcframework` writes), so the build
# only needs the command-line tools, not the full Xcode.
XCF="$VENDOR/whisper.xcframework"
SLICE="macos-$ARCH"
rm -rf "$XCF"
mkdir -p "$XCF/$SLICE"
mv "$TMP/libwhisper.a" "$XCF/$SLICE/libwhisper.a"
mv "$HEADERS" "$XCF/$SLICE/Headers"
cat > "$XCF/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>AvailableLibraries</key>
	<array>
		<dict>
			<key>BinaryPath</key>
			<string>libwhisper.a</string>
			<key>HeadersPath</key>
			<string>Headers</string>
			<key>LibraryIdentifier</key>
			<string>$SLICE</string>
			<key>LibraryPath</key>
			<string>libwhisper.a</string>
			<key>SupportedArchitectures</key>
			<array>
				<string>$ARCH</string>
			</array>
			<key>SupportedPlatform</key>
			<string>macos</string>
		</dict>
	</array>
	<key>CFBundlePackageType</key>
	<string>XFWK</string>
	<key>XCFrameworkFormatVersion</key>
	<string>1.0</string>
</dict>
</plist>
PLIST
echo "$WANT" > "$STAMP"
echo "whisper.xcframework (static) ready in Vendor/"
