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
    private var lastUsed = Date()
    // Only touched on main.
    private var requestedModelID: String?

    typealias Loader = (ModelInfo, URL) throws -> TranscriptionEngine

    let modelsDirectory: URL
    private let loader: Loader
    private let warmUp: (TranscriptionEngine) -> Void
    private let checksumMatches: (ModelInfo, URL) -> Bool

    init(modelsDirectory: URL = ModelCatalog.modelsDirectory,
         loader: @escaping Loader = { try EngineFactory.load($0, from: $1) },
         warmUp: @escaping (TranscriptionEngine) -> Void = EngineFactory.warmUp,
         checksumMatches: @escaping (ModelInfo, URL) -> Bool = ModelVerifier.matches) {
        self.modelsDirectory = modelsDirectory
        self.loader = loader
        self.warmUp = warmUp
        self.checksumMatches = checksumMatches
    }

    /// Files already checked in this run, by path, size, modification date and inode, so
    /// switching back to a model doesn't hash it again. Only touched on `queue`.
    private var verifiedFiles: [String: String] = [:]

    private func verify(_ model: ModelInfo, at url: URL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return false }
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? -1
        let modified = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let fingerprint = "\(model.sha256)|\(size)|\(modified)|\(inode)"
        if verifiedFiles[url.path] == fingerprint { return true }
        let started = Date()
        guard checksumMatches(model, url) else { return false }
        verifiedFiles[url.path] = fingerprint
        Log.info("Verified \(model.id) checksum in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        return true
    }

    func isInstalled(_ model: ModelInfo) -> Bool {
        ModelCatalog.isInstalled(model, in: modelsDirectory)
    }

    var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    /// Loads (and warms up) the model unless it is already the active one.
    func ensureLoaded(_ model: ModelInfo) {
        guard isInstalled(model) else {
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
                let fileURL = ModelCatalog.localURL(for: model, in: self.modelsDirectory)
                guard self.verify(model, at: fileURL) else {
                    Log.error("\(model.id) doesn't match its published checksum; not loading it")
                    DispatchQueue.main.async {
                        if self.requestedModelID == model.id {
                            self.state = .failed("\(model.displayName) doesn't match its published checksum. Delete it in Settings › Models and download it again.")
                        }
                    }
                    return
                }
                do {
                    let started = Date()
                    let engine = try self.loader(model, fileURL)
                    self.warmUp(engine)
                    self.engine = engine
                    self.engineModelID = model.id
                    self.lastUsed = Date()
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

    /// Frees the model before the app exits. whisper.cpp's Metal backend aborts in its static
    /// destructors if model memory is still allocated at exit, which made Quit crash the app.
    /// Waits for any transcription in progress; the engine queue never waits on main, so this
    /// can't deadlock.
    func shutdown() {
        queue.sync {
            engine = nil
            engineModelID = nil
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

    /// Called when a dictation starts. After a while unused, macOS may compress or swap the
    /// model's memory to make room for other apps, and the next transcription then stalls for
    /// seconds while it is read back in. A tiny inference now, while the user is still speaking,
    /// brings it back so the real transcription right after runs at full speed. When the model
    /// is still in memory this costs a few tens of milliseconds and finishes long before key-up.
    func prewarmIfIdle(after idle: TimeInterval = 60) {
        queue.async { [weak self] in
            guard let self, let engine = self.engine else { return }
            let idleFor = Date().timeIntervalSince(self.lastUsed)
            guard idleFor >= idle else { return }
            let started = Date()
            self.warmUp(engine)
            self.lastUsed = Date()
            Log.info("Pre-warmed model after \(Int(idleFor)) s unused in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
        }
    }

    /// Transcribes on the engine queue. Calls made while a model is loading wait for it.
    func transcribe(_ samples: [Float], options: TranscriptionOptions) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let engine = self.engine else {
                    continuation.resume(throwing: EngineError.transcriptionFailed("No speech model is loaded."))
                    return
                }
                defer { self.lastUsed = Date() }
                do {
                    continuation.resume(returning: try engine.transcribe(samples, options: options))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
