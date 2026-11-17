import Foundation

/// Options that influence a single transcription.
public struct TranscriptionOptions: Sendable, Equatable {
    /// ISO language code ("en", "ar", "de", …). `nil` or `"auto"` means auto-detect.
    public var language: String?
    /// Words or phrases that should be recognised (names, jargon). Only Whisper uses this.
    public var vocabulary: [String]

    public init(language: String? = nil, vocabulary: [String] = []) {
        self.language = language
        self.vocabulary = vocabulary
    }

    /// Whisper-style initial prompt built from the vocabulary list.
    public var vocabularyPrompt: String? {
        let words = vocabulary
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        return "Vocabulary: " + words.joined(separator: ", ") + "."
    }
}

/// A loaded speech-to-text model. Implementations are *not* required to be thread-safe;
/// callers serialise access (see `EngineHost` in the app).
public protocol TranscriptionEngine: AnyObject {
    var displayName: String { get }
    func transcribe(_ samples: [Float], options: TranscriptionOptions) throws -> String
}

public enum EngineError: LocalizedError {
    case modelMissing(String)
    case modelLoadFailed(String)
    case transcriptionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelMissing(let path): return "Model file not found at \(path)."
        case .modelLoadFailed(let path): return "Could not load the model at \(path)."
        case .transcriptionFailed(let reason): return "Transcription failed: \(reason)"
        }
    }
}

public enum EngineFactory {
    /// Loads the engine for a catalog model from disk. This is slow (hundreds of ms to seconds);
    /// call it off the main thread.
    public static func load(_ model: ModelInfo, from url: URL, useGPU: Bool = true) throws -> TranscriptionEngine {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw EngineError.modelMissing(url.path)
        }
        switch model.engine {
        case .whisper: return try WhisperEngine(modelURL: url, displayName: model.displayName, useGPU: useGPU)
        case .parakeet: return try ParakeetEngine(modelURL: url, displayName: model.displayName, useGPU: useGPU)
        }
    }

    /// Runs one throwaway inference so Metal pipelines are compiled before the user's first dictation.
    public static func warmUp(_ engine: TranscriptionEngine) {
        let silence = [Float](repeating: 0, count: 16_000)
        _ = try? engine.transcribe(silence, options: TranscriptionOptions(language: "en"))
    }

    static var threadCount: Int32 {
        Int32(max(2, min(8, ProcessInfo.processInfo.activeProcessorCount - 2)))
    }
}

/// Silences the native library's stderr chatter unless `SPEAK_VERBOSE=1`.
enum NativeLogging {
    static let verbose = ProcessInfo.processInfo.environment["SPEAK_VERBOSE"] == "1"
}
