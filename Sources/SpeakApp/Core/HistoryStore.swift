import Combine
import Foundation

struct HistoryEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date: Date
    var text: String
    var appName: String?
    var audioSeconds: Double
    var processingMs: Int
    var model: String
    var polished: Bool
}

/// Recent dictations, stored only on this Mac (~/Library/Application Support/SpeakEverything/history.json).
/// The folder is 0700 and the file 0600, saves happen one at a time in order, and a file that
/// can't be read is kept as a backup rather than overwritten.
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = []
    private let limit = 200
    let url: URL
    /// Serial, so an older save can never land after a newer one (which made "Delete all"
    /// come back).
    private let queue = DispatchQueue(label: "speakeverything.history", qos: .utility)

    init(directory: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        url = directory.appendingPathComponent("history.json")
        guard let data = try? Data(contentsOf: url) else { return }
        if let decoded = try? JSONDecoder().decode([HistoryEntry].self, from: data) {
            entries = decoded
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } else {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let backup = directory.appendingPathComponent("history.corrupt-\(stamp).json")
            try? fm.moveItem(at: url, to: backup)
            Log.error("History file couldn't be read; kept it as \(backup.lastPathComponent) and started a new one")
        }
    }

    func add(_ entry: HistoryEntry) {
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
        save()
    }

    func remove(_ entry: HistoryEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    /// Waits for pending saves (tests, and before quitting).
    func flush() {
        queue.sync {}
    }

    private func save() {
        let snapshot = entries
        let url = url
        queue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            // Write a private temporary file, then rename it over the old one: atomic, and the
            // file is never readable by others, not even briefly.
            let temp = url.deletingLastPathComponent().appendingPathComponent(".history-\(UUID().uuidString).tmp")
            guard FileManager.default.createFile(atPath: temp.path, contents: data,
                                                 attributes: [.posixPermissions: 0o600]) else { return }
            if rename(temp.path, url.path) != 0 {
                try? FileManager.default.removeItem(at: temp)
            }
        }
    }
}
