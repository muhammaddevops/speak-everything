import Combine
import Foundation
import SpeakCore

/// Owns the loaded speech model and runs every transcription on one serial background queue.
/// `engine` is only touched on `queue`; published state only on main.
final class EngineHost: ObservableObject, @unchecked Sendable {
    enum State: Equatable {
        case idle
        case loading(String)
        case ready(String)
        case missing(String)
        case failed(String)

        var description: String {
            switch self {
            case .idle: return "No model loaded"
            case .loading(let name): return "Loading \(name)…"
            case .ready(let name): return name
            case .missing(let name): return "\(name) isn't downloaded"
            case .failed(let message): return message
            }
        }
    }

    @Published private(set) var state: State = .idle

    private let queue = DispatchQueue(label: "speakeverything.engine", qos: .userInitiated)
    // Only touched on `queue`.
    private var engine: TranscriptionEngine?
    private var engineModelID: String?
    // Only touched on main.
    private var requestedModelID: String?

    var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    /// Loads (and warms up) the model unless it is already the active one.
    func ensureLoaded(_ model: ModelInfo) {
        guard ModelCatalog.isInstalled(model) else {
            requestedModelID = model.id
            state = .missing(model.displayName)
            return
        }
        if requestedModelID == model.id, state == .ready(model.displayName) || state == .loading(model.displayName) {
            return
        }
        requestedModelID = model.id
        state = .loading(model.displayName)
        queue.async { [weak self] in
            guard let self else { return }
            if self.engineModelID != model.id || self.engine == nil {
                self.engine = nil // release the old model first to keep peak memory down
                self.engineModelID = nil
                do {
                    let started = Date()
                    let engine = try EngineFactory.load(model, from: ModelCatalog.localURL(for: model))
                    EngineFactory.warmUp(engine)
                    self.engine = engine
                    self.engineModelID = model.id
                    Log.info("Loaded \(model.id) in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                } catch {
                    Log.error("Failed to load \(model.id): \(error.localizedDescription)")
                    DispatchQueue.main.async {
                        if self.requestedModelID == model.id { self.state = .failed(error.localizedDescription) }
                    }
                    return
                }
            }
            DispatchQueue.main.async {
                if self.requestedModelID == model.id { self.state = .ready(model.displayName) }
            }
        }
    }

    func unload() {
        requestedModelID = nil
        state = .idle
        queue.async { [weak self] in
            self?.engine = nil
            self?.engineModelID = nil
        }
    }

    /// Transcribes on the engine queue. Calls made while a model is loading wait for it.
    func transcribe(_ samples: [Float], options: TranscriptionOptions) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let engine = self?.engine else {
                    continuation.resume(throwing: EngineError.transcriptionFailed("No speech model is loaded."))
                    return
                }
                do {
                    continuation.resume(returning: try engine.transcribe(samples, options: options))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
