import Foundation
import whisper

/// OpenAI Whisper running through whisper.cpp (Metal accelerated).
public final class WhisperEngine: TranscriptionEngine {
    public let displayName: String
    private let ctx: OpaquePointer

    private static let silenceLogsOnce: Void = {
        if !NativeLogging.verbose {
            whisper_log_set({ _, _, _ in }, nil)
        }
    }()

    public init(modelURL: URL, displayName: String = "Whisper", useGPU: Bool = true) throws {
        _ = Self.silenceLogsOnce
        var cparams = whisper_context_default_params()
        cparams.use_gpu = useGPU
        cparams.flash_attn = useGPU
        guard let ctx = whisper_init_from_file_with_params(modelURL.path, cparams) else {
            throw EngineError.modelLoadFailed(modelURL.path)
        }
        self.ctx = ctx
        self.displayName = displayName
    }

    deinit {
        whisper_free(ctx)
    }

    public func transcribe(_ samples: [Float], options: TranscriptionOptions) throws -> String {
        // whisper.cpp refuses input shorter than one second, so pad short clips with silence.
        var audio = samples
        let minimum = 17_600 // 1.1 s at 16 kHz
        if audio.count < minimum {
            audio.append(contentsOf: [Float](repeating: 0, count: minimum - audio.count))
        }

        var params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY)
        params.n_threads = EngineFactory.threadCount
        params.translate = false
        params.no_context = true
        params.no_timestamps = true
        params.single_segment = false
        params.print_special = false
        params.print_progress = false
        params.print_realtime = false
        params.print_timestamps = false
        params.suppress_blank = true
        params.suppress_nst = true

        let language = (options.language?.isEmpty == false) ? options.language! : "auto"
        let languagePtr = strdup(language)
        defer { free(languagePtr) }
        params.language = UnsafePointer(languagePtr)
        params.detect_language = false

        let promptPtr = options.vocabularyPrompt.map { strdup($0) } ?? nil
        defer { free(promptPtr) }
        if let promptPtr { params.initial_prompt = UnsafePointer(promptPtr) }

        let rc = audio.withUnsafeBufferPointer { buffer in
            whisper_full(ctx, params, buffer.baseAddress, Int32(buffer.count))
        }
        guard rc == 0 else { throw EngineError.transcriptionFailed("whisper_full returned \(rc)") }

        var pieces: [String] = []
        let count = whisper_full_n_segments(ctx)
        for i in 0..<count {
            // Segments the model itself is confident contain no speech are dropped; this is the
            // main source of "Thank you." style hallucinations on silence.
            if whisper_full_get_segment_no_speech_prob(ctx, i) > 0.85 { continue }
            if let cText = whisper_full_get_segment_text(ctx, i) {
                pieces.append(String(cString: cText))
            }
        }
        return pieces.joined()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
