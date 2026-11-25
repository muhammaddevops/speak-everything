import CryptoKit
import XCTest
@testable import SpeakApp
import SpeakCore

/// Serves canned responses so downloads can be tested without the network.
final class StubURLProtocol: URLProtocol {
    struct Reply {
        var status: Int
        var body: Data
    }

    nonisolated(unsafe) static var replies: [String: Reply] = [:]
    nonisolated(unsafe) static var requests: [URLRequest] = []
    static let lock = NSLock()

    static func reset() {
        lock.lock(); replies = [:]; requests = []; lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.requests.append(request)
        let reply = Self.replies[request.url?.absoluteString ?? ""] ?? Reply(status: 404, body: Data())
        Self.lock.unlock()
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Length": "\(reply.body.count)"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return config
    }
}

/// Problem 2: a download is only installed when it matches the pinned checksum.
final class ModelDownloadTests: XCTestCase {
    private var dir: URL!
    private let contents = Data((0..<50_000).map { UInt8($0 % 199) })

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        StubURLProtocol.reset()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: dir)
        StubURLProtocol.reset()
    }

    private var model: ModelInfo {
        ModelInfo(id: "test-model", displayName: "Test", summary: "", engine: .whisper, fileName: "test.bin",
                  repository: "example/test", revision: String(repeating: "b", count: 40),
                  sha256: SHA256.hash(data: contents).map { String(format: "%02x", $0) }.joined(),
                  sizeBytes: Int64(contents.count), languages: "", license: "")
    }

    private func download(serving body: Data, status: Int = 200) -> (ModelDownloader, ModelInfo) {
        let model = model
        StubURLProtocol.replies[model.url.absoluteString] = .init(status: status, body: body)
        let downloader = ModelDownloader(modelsDirectory: dir, configuration: StubURLProtocol.configuration())
        let installed = expectation(description: "download finished")
        var fulfilled = false
        let observer = downloader.$revision.dropFirst().sink { _ in
            if !fulfilled { fulfilled = true; installed.fulfill() }
        }
        downloader.download(model)
        wait(for: [installed], timeout: 10)
        observer.cancel()
        return (downloader, model)
    }

    func testMatchingDownloadIsInstalled() {
        let (downloader, model) = download(serving: contents)
        XCTAssertTrue(downloader.isInstalled(model))
        XCTAssertNil(downloader.errors[model.id])
        XCTAssertEqual(StubURLProtocol.requests.first?.url, model.url)
    }

    func testSameSizeWrongContentIsRejectedAndDeleted() {
        var wrong = contents
        wrong[123] ^= 0x55
        let (downloader, model) = download(serving: wrong)
        XCTAssertFalse(downloader.isInstalled(model))
        XCTAssertTrue(downloader.errors[model.id]?.contains("checksum") == true)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        XCTAssertEqual(leftovers, [], "rejected file left on disk")
    }

    func testHTTPErrorIsReported() {
        let (downloader, model) = download(serving: Data("Not found".utf8), status: 404)
        XCTAssertFalse(downloader.isInstalled(model))
        XCTAssertEqual(downloader.errors[model.id], "Download failed (HTTP 404).")
    }
}
