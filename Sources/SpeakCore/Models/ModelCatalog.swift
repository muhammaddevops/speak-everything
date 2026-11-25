import Foundation

public enum EngineKind: String, Codable, Sendable {
    case whisper
    case parakeet
}

/// A downloadable speech model. All models are open-weight and fetched from Hugging Face.
public struct ModelInfo: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let summary: String
    public let engine: EngineKind
    public let fileName: String
    public let url: URL
    public let sizeBytes: Int64
    public let languages: String
    public let license: String
    /// Whisper can be biased towards custom words with an initial prompt; Parakeet cannot.
    public var supportsVocabulary: Bool { engine == .whisper }
    /// Whisper can be pinned to one language; Parakeet always auto-detects.
    public var supportsLanguageSelection: Bool { engine == .whisper }

    public var sizeDescription: String {
        ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file)
    }
}

public enum ModelCatalog {
    public static let parakeetV3 = ModelInfo(
        id: "parakeet-tdt-0.6b-v3-q8_0",
        displayName: "Parakeet TDT v3",
        summary: "Fastest and most accurate for English and European languages.",
        engine: .parakeet,
        fileName: "ggml-parakeet-tdt-0.6b-v3-q8_0.bin",
        url: URL(string: "https://huggingface.co/ggml-org/parakeet-GGUF/resolve/main/ggml-parakeet-tdt-0.6b-v3-q8_0.bin")!,
        sizeBytes: 668_757_119,
        languages: "English + 24 European languages (auto-detected)",
        license: "CC-BY-4.0 (NVIDIA)"
    )

    public static let whisperLargeTurbo = ModelInfo(
        id: "whisper-large-v3-turbo-q5_0",
        displayName: "Whisper Large v3 Turbo",
        summary: "99 languages including Arabic, Urdu, Hindi, Chinese. Supports custom vocabulary.",
        engine: .whisper,
        fileName: "ggml-large-v3-turbo-q5_0.bin",
        url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-large-v3-turbo-q5_0.bin")!,
        sizeBytes: 574_041_195,
        languages: "99 languages",
        license: "MIT (OpenAI)"
    )

    public static let whisperSmallEn = ModelInfo(
        id: "whisper-small.en-q5_1",
        displayName: "Whisper Small (English)",
        summary: "Smaller English-only Whisper. Good on older Macs.",
        engine: .whisper,
        fileName: "ggml-small.en-q5_1.bin",
        url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en-q5_1.bin")!,
        sizeBytes: 190_098_681,
        languages: "English",
        license: "MIT (OpenAI)"
    )

    public static let whisperBaseEn = ModelInfo(
        id: "whisper-base.en-q5_1",
        displayName: "Whisper Base (English)",
        summary: "Tiny and quick to download, lower accuracy.",
        engine: .whisper,
        fileName: "ggml-base.en-q5_1.bin",
        url: URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.en-q5_1.bin")!,
        sizeBytes: 59_721_011,
        languages: "English",
        license: "MIT (OpenAI)"
    )

    public static let all: [ModelInfo] = [parakeetV3, whisperLargeTurbo, whisperSmallEn, whisperBaseEn]
    public static let defaultModel = parakeetV3

    public static func model(id: String) -> ModelInfo? {
        all.first { $0.id == id }
    }

    public static var modelsDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("SpeakEverything/Models", isDirectory: true)
    }

    public static func localURL(for model: ModelInfo, in directory: URL = modelsDirectory) -> URL {
        directory.appendingPathComponent(model.fileName)
    }

    public static func isInstalled(_ model: ModelInfo, in directory: URL = modelsDirectory) -> Bool {
        let url = localURL(for: model, in: directory)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return false }
        return size.int64Value == model.sizeBytes
    }
}
