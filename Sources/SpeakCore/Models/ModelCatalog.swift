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
    /// Hugging Face repository, for example "ggml-org/parakeet-GGUF".
    public let repository: String
    /// The repository commit the file is downloaded from, so the link never follows later changes.
    public let revision: String
    /// SHA-256 of the file, checked after download and before every load.
    public let sha256: String
    public let sizeBytes: Int64
    public let languages: String
    public let license: String

    public init(id: String, displayName: String, summary: String, engine: EngineKind, fileName: String,
                repository: String, revision: String, sha256: String, sizeBytes: Int64,
                languages: String, license: String) {
        self.id = id
        self.displayName = displayName
        self.summary = summary
        self.engine = engine
        self.fileName = fileName
        self.repository = repository
        self.revision = revision
        self.sha256 = sha256
        self.sizeBytes = sizeBytes
        self.languages = languages
        self.license = license
    }

    public var url: URL {
        URL(string: "https://huggingface.co/\(repository)/resolve/\(revision)/\(fileName)")!
    }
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
        repository: "ggml-org/parakeet-GGUF",
        revision: "35156454d1a39de06863303dd209fd2bed6ee079",
        sha256: "4d64e9e96c2792186d072fde0034df0ad670cf680a2f53069052ead827fd600e",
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
        repository: "ggerganov/whisper.cpp",
        revision: "5359861c739e955e79d9a303bcbc70fb988958b1",
        sha256: "394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2",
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
        repository: "ggerganov/whisper.cpp",
        revision: "5359861c739e955e79d9a303bcbc70fb988958b1",
        sha256: "bfdff4894dcb76bbf647d56263ea2a96645423f1669176f4844a1bf8e478ad30",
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
        repository: "ggerganov/whisper.cpp",
        revision: "5359861c739e955e79d9a303bcbc70fb988958b1",
        sha256: "4baf70dd0d7c4247ba2b81fafd9c01005ac77c2f9ef064e00dcf195d0e2fdd2f",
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
