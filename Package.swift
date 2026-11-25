// swift-tools-version:5.10
import PackageDescription

// SpeakEverything — open-source, on-device, system-wide push-to-talk dictation for macOS.
//
// Speech recognition is provided by whisper.cpp (MIT), which ships both OpenAI Whisper and
// NVIDIA Parakeet TDT inference on Metal. `scripts/build-whisper.sh` (run by `make`) downloads
// the whisper.cpp source, checks its SHA-256 and builds it into Vendor/ as a static library.
//
// Modules, from the bottom up:
//   SpeakText    pure logic (text clean-up, hotkey state machine, AI prompt and output check);
//                Foundation only, so it also builds and tests on Linux
//   SpeakCore    speech engines, audio processing, model catalog, AI polish networking
//   SpeakApp     the app's logic and UI. It reaches the OS only through the protocols in
//                SystemServices.swift, so tests can run it with fakes
//   SpeakSystem  the real implementations: keyboard tap, microphone, synthetic ⌘V, the
//                Accessibility API, permission requests. Test targets never link it, and
//                scripts/check-no-prompt-symbols.sh makes sure of that
//   SpeakEverything          the app: wires SpeakSystem into SpeakApp
//   SpeakEverythingTestHost  test-only stand-in for the app with fake system services and its own
//                identity, so tests never touch the real app's permissions. Never shipped.

#if os(Linux)
let package = Package(
    name: "SpeakEverything",
    products: [.library(name: "SpeakText", targets: ["SpeakText"])],
    targets: [
        .target(name: "SpeakText"),
        .testTarget(name: "SpeakTextTests", dependencies: ["SpeakText"]),
    ]
)
#else
let package = Package(
    name: "SpeakEverything",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SpeakEverything", targets: ["SpeakEverything"]),
        .executable(name: "speak-cli", targets: ["speak-cli"]),
        .executable(name: "SpeakEverythingTestHost", targets: ["SpeakEverythingTestHost"]),
        .library(name: "SpeakCore", targets: ["SpeakCore"]),
    ],
    targets: [
        .binaryTarget(name: "whisper", path: "Vendor/whisper.xcframework"),
        .target(name: "SpeakText"),
        .target(name: "SpeakCore", dependencies: ["SpeakText", "whisper"]),
        .target(name: "SpeakApp", dependencies: ["SpeakCore"]),
        .target(name: "SpeakSystem", dependencies: ["SpeakApp", "SpeakCore"]),
        .executableTarget(name: "SpeakEverything", dependencies: ["SpeakApp", "SpeakSystem"]),
        .target(name: "SpeakTestSupport", dependencies: ["SpeakApp", "SpeakCore"]),
        .executableTarget(name: "SpeakEverythingTestHost", dependencies: ["SpeakApp", "SpeakCore", "SpeakTestSupport"]),
        .executableTarget(name: "speak-cli", dependencies: ["SpeakCore"]),
        .testTarget(name: "SpeakTextTests", dependencies: ["SpeakText"]),
        .testTarget(name: "SpeakCoreTests", dependencies: ["SpeakCore", "SpeakTestSupport"]),
        .testTarget(name: "SpeakAppTests", dependencies: ["SpeakApp", "SpeakCore", "SpeakTestSupport"]),
    ]
)
#endif
