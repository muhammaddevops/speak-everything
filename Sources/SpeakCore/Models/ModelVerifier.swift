import CryptoKit
import Foundation

/// Checks model files against the SHA-256 pinned in the catalog. A model is parsed by C++ code
/// inside a process that holds microphone and keyboard permissions, so only the exact published
/// file may ever be loaded.
public enum ModelVerifier {
    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: 8 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public static func matches(_ model: ModelInfo, at url: URL) -> Bool {
        (try? sha256(of: url)) == model.sha256
    }
}
