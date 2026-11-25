import CryptoKit
import XCTest
@testable import SpeakCore

/// Problem 2: model files were checked by size only, and links followed the latest upstream version.
final class ModelIntegrityTests: XCTestCase {
    func testEveryModelIsPinnedToAFixedVersionAndChecksum() {
        for model in ModelCatalog.all {
            let url = model.url.absoluteString
            XCTAssertFalse(url.contains("/resolve/main/"), "\(model.id) follows the latest upstream version")
            XCTAssertNotNil(url.range(of: "/resolve/[0-9a-f]{40}/", options: .regularExpression),
                            "\(model.id) isn't pinned to a commit")
            XCTAssertNotNil(model.sha256.range(of: "^[0-9a-f]{64}$", options: .regularExpression),
                            "\(model.id) has no SHA-256")
        }
    }

    func testVerifierAcceptsTheRightFileAndRejectsATamperedOne() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let good = Data((0..<10_000_000).map { UInt8($0 % 251) }) // spans several read chunks
        let expected = SHA256.hash(data: good).map { String(format: "%02x", $0) }.joined()
        let file = dir.appendingPathComponent("model.bin")
        try good.write(to: file)
        XCTAssertEqual(try ModelVerifier.sha256(of: file), expected)

        var tampered = good
        tampered[5_000_000] ^= 0xFF
        try tampered.write(to: file)
        XCTAssertNotEqual(try ModelVerifier.sha256(of: file), expected)
    }
}
