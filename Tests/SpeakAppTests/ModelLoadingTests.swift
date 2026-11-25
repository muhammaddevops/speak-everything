import CryptoKit
import XCTest
@testable import SpeakApp
import SpeakCore
import SpeakTestSupport

/// Problem 2: a replaced or corrupted model file must never reach the C++ model loader.
final class ModelLoadingTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
    }

    private func model(for contents: Data) -> ModelInfo {
        let sha = SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined()
        return ModelInfo(id: "test-model", displayName: "Test", summary: "", engine: .whisper,
                         fileName: "test.bin", repository: "example/test", revision: String(repeating: "a", count: 40),
                         sha256: sha, sizeBytes: Int64(contents.count), languages: "", license: "")
    }

    private func waitForState(_ host: EngineHost, timeout: TimeInterval = 5,
                              until done: (EngineHost.State) -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while !done(host.state), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func testTamperedModelIsNotLoaded() throws {
        let original = Data(repeating: 7, count: 4096)
        let info = model(for: original)
        var tampered = original
        tampered[100] = 8 // same size, different content
        try tampered.write(to: dir.appendingPathComponent(info.fileName))

        var loads = 0
        let host = EngineHost(modelsDirectory: dir, loader: { _, _ in
            loads += 1
            return ScriptedEngine(replies: ["hi"])
        }, warmUp: { _ in })
        host.ensureLoaded(info)
        waitForState(host) { if case .failed = $0 { return true }; return false }

        guard case .failed(let message) = host.state else { return XCTFail("state is \(host.state)") }
        XCTAssertTrue(message.contains("checksum"), message)
        XCTAssertEqual(loads, 0, "the tampered file reached the model loader")
    }

    func testIntactModelLoads() throws {
        let contents = Data(repeating: 7, count: 4096)
        let info = model(for: contents)
        try contents.write(to: dir.appendingPathComponent(info.fileName))
        let host = EngineHost(modelsDirectory: dir, loader: { _, _ in ScriptedEngine(replies: ["hi"]) }, warmUp: { _ in })
        host.ensureLoaded(info)
        waitForState(host) { $0 == .ready("Test") }
        XCTAssertEqual(host.state, .ready("Test"))
    }
}
