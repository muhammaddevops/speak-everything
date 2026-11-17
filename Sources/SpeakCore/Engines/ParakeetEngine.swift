import Foundation
import whisper

/// NVIDIA Parakeet TDT 0.6B v3 running through whisper.cpp's `parakeet` API (Metal accelerated).
/// Very fast and accurate; auto-detects 25 European languages and emits punctuation and casing.
public final class ParakeetEngine: TranscriptionEngine {
    public let displayName: String
    private let ctx: OpaquePointer

    private static let silenceLogsOnce: Void = {
        if !NativeLogging.verbose {
            parakeet_log_set({ _, _, _ in }, nil)
            whisper_log_set({ _, _, _ in }, nil)
        }
    }()

    public init(modelURL: URL, displayName: String = "Parakeet", useGPU: Bool = true) throws {
        _ = Self.silenceLogsOnce
        var cparams = parakeet_context_default_params()
        cparams.use_gpu = useGPU
        guard let ctx = parakeet_init_from_file_with_params(modelURL.path, cparams) else {
            throw EngineError.modelLoadFailed(modelURL.path)
        }
        self.ctx = ctx
        self.displayName = displayName
    }

    deinit {
        parakeet_free(ctx)
    }

    public func transcribe(_ samples: [Float], options: TranscriptionOptions) throws -> String {
        var audio = samples
        let minimum = 8_000 // 0.5 s
        if audio.count < minimum {
            audio.append(contentsOf: [Float](repeating: 0, count: minimum - audio.count))
        }

        var params = parakeet_full_default_params(PARAKEET_SAMPLING_GREEDY)
        params.n_threads = EngineFactory.threadCount
        params.no_context = true

        let rc = audio.withUnsafeBufferPointer { buffer in
            parakeet_full(ctx, params, buffer.baseAddress, Int32(buffer.count))
        }
        guard rc == 0 else { throw EngineError.transcriptionFailed("parakeet_full returned \(rc)") }

        var pieces: [String] = []
        let count = parakeet_full_n_segments(ctx)
        for i in 0..<count {
            if let cText = parakeet_full_get_segment_text(ctx, i) {
                pieces.append(String(cString: cText))
            }
        }
        return pieces.joined(separator: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
