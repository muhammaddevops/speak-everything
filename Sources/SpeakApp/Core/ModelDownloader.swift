import Combine
import Foundation
import SpeakCore

/// Downloads speech models from Hugging Face with progress reporting.
final class ModelDownloader: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published private(set) var progress: [String: Double] = [:]
    @Published private(set) var errors: [String: String] = [:]
    /// Bumped whenever a model is installed or removed so views re-check the disk.
    @Published private(set) var revision = 0

    var onInstalled: ((ModelInfo) -> Void)?

    let modelsDirectory: URL
    private let configuration: URLSessionConfiguration
    private var tasks: [Int: ModelInfo] = [:]
    private var verifying: Set<String> = []
    private lazy var session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)

    init(modelsDirectory: URL = ModelCatalog.modelsDirectory, configuration: URLSessionConfiguration = .default) {
        self.modelsDirectory = modelsDirectory
        self.configuration = configuration
    }

    func isInstalled(_ model: ModelInfo) -> Bool { ModelCatalog.isInstalled(model, in: modelsDirectory) }
    func localURL(for model: ModelInfo) -> URL { ModelCatalog.localURL(for: model, in: modelsDirectory) }

    func isDownloading(_ model: ModelInfo) -> Bool { progress[model.id] != nil }

    func download(_ model: ModelInfo) {
        guard !isDownloading(model) else { return }
        errors[model.id] = nil
        progress[model.id] = 0
        let task = session.downloadTask(with: model.url)
        tasks[task.taskIdentifier] = model
        task.resume()
        Log.info("Downloading \(model.id) from \(model.url.absoluteString)")
    }

    func cancel(_ model: ModelInfo) {
        session.getAllTasks { tasks in
            DispatchQueue.main.async {
                for task in tasks where self.tasks[task.taskIdentifier]?.id == model.id { task.cancel() }
                self.progress[model.id] = nil
            }
        }
    }

    func delete(_ model: ModelInfo) {
        try? FileManager.default.removeItem(at: localURL(for: model))
        revision += 1
    }

    // MARK: URLSessionDownloadDelegate (delivered on the main queue)

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let model = tasks[downloadTask.taskIdentifier] else { return }
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : model.sizeBytes
        progress[model.id] = min(1, Double(totalBytesWritten) / Double(expected))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let model = tasks[downloadTask.taskIdentifier] else { return }
        if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
            errors[model.id] = "Download failed (HTTP \(http.statusCode))."
            return
        }
        // URLSession deletes `location` when this returns, so stage the file next to its final
        // place now and check it in the background.
        let destination = localURL(for: model)
        let staged = destination.appendingPathExtension("part")
        do {
            try FileManager.default.createDirectory(at: modelsDirectory, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: staged)
            try FileManager.default.moveItem(at: location, to: staged)
        } catch {
            errors[model.id] = error.localizedDescription
            return
        }
        verifying.insert(model.id)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let ok = ModelVerifier.matches(model, at: staged)
            DispatchQueue.main.async {
                guard let self else { return }
                self.verifying.remove(model.id)
                if ok {
                    try? FileManager.default.removeItem(at: destination)
                    do {
                        try FileManager.default.moveItem(at: staged, to: destination)
                        Log.info("Installed \(model.id) (checksum verified)")
                    } catch {
                        self.errors[model.id] = error.localizedDescription
                    }
                } else {
                    try? FileManager.default.removeItem(at: staged)
                    self.errors[model.id] = "The downloaded file doesn't match its published checksum, so it was deleted. Please try again."
                    Log.error("Download of \(model.id) failed its checksum check")
                }
                self.finish(model)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let model = tasks.removeValue(forKey: task.taskIdentifier) else { return }
        if let error = error as NSError?, error.code != NSURLErrorCancelled {
            errors[model.id] = error.localizedDescription
            Log.error("Download of \(model.id) failed: \(error.localizedDescription)")
        }
        // A successful download finishes once its checksum has been checked.
        if !verifying.contains(model.id) { finish(model) }
    }

    private func finish(_ model: ModelInfo) {
        progress[model.id] = nil
        revision += 1
        if isInstalled(model) { onInstalled?(model) }
    }
}
