// swift-tools-version:5.10
import PackageDescription

// SpeakEverything — open-source, on-device, system-wide push-to-talk dictation for macOS.
//
// Speech recognition is provided by whisper.cpp (MIT), which ships both OpenAI Whisper
// and NVIDIA Parakeet TDT inference on Metal. We consume the official prebuilt
// XCFramework from the whisper.cpp GitHub releases; run `scripts/fetch-whisper.sh`
// (or `make`) once to download and checksum-verify it into Vendor/.
let package = Package(
    name: "SpeakEverything",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "SpeakEverything", targets: ["SpeakEverything"]),
        .executable(name: "speak-cli", targets: ["speak-cli"]),
        .library(name: "SpeakCore", targets: ["SpeakCore"]),
    ],
    targets: [
        .binaryTarget(
            name: "whisper",
            path: "Vendor/whisper.xcframework"
        ),
        .target(
            name: "SpeakCore",
            dependencies: ["whisper"]
        ),
        .executableTarget(
            name: "SpeakEverything",
            dependencies: ["SpeakCore"]
        ),
        .executableTarget(
            name: "speak-cli",
            dependencies: ["SpeakCore"]
        ),
        .testTarget(
            name: "SpeakCoreTests",
            dependencies: ["SpeakCore"]
        ),
    ]
)
