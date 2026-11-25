import Foundation
import os

/// Logs to the unified log and to ~/Library/Logs/SpeakEverything.log.
/// Transcript text is never logged, only lengths and timings.
public enum Log {
    private static let logger = Logger(subsystem: "io.github.muhammaddevops.speakeverything", category: "app")
    private static let queue = DispatchQueue(label: "speakeverything.log", qos: .utility)
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let lock = NSLock()
    /// Nothing is written to a file until this is set, so tests never touch the real log.
    private static var directory: URL?

    /// Sets the folder the log file is written to. Called once at startup (tests use a temporary folder).
    public static func configure(directory: URL) {
        lock.lock()
        self.directory = directory
        lock.unlock()
        // Older versions created the log readable by everyone.
        let file = directory.appendingPathComponent("SpeakEverything.log")
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    public static var fileURL: URL? {
        lock.lock()
        defer { lock.unlock() }
        return directory?.appendingPathComponent("SpeakEverything.log")
    }

    public static func info(_ message: String) {
        logger.info("\(message, privacy: .public)")
        append("INFO ", message)
    }

    public static func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
        append("ERROR", message)
    }

    /// Waits until everything logged so far has been written (for tests).
    public static func flush() {
        queue.sync {}
    }

    private static func append(_ level: String, _ message: String) {
        guard let url = fileURL else { return }
        let line = "\(formatter.string(from: Date())) \(level) \(message)\n"
        queue.async {
            guard let data = line.data(using: .utf8) else { return }
            let fm = FileManager.default
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber, size.intValue > 2_000_000 {
                try? fm.removeItem(at: url)
            }
            if !fm.fileExists(atPath: url.path) {
                fm.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            if let handle = try? FileHandle(forWritingTo: url) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            }
        }
    }
}
