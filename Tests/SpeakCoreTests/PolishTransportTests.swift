import XCTest
@testable import SpeakCore
import SpeakTestSupport

/// Problem 6: the AI polish server address. All traffic goes to an in-process stub.
final class PolishTransportTests: XCTestCase {
    private let said = "so um we should move the meeting to tuesday"
    private let context = PolishContext(appName: "Notes", bundleID: "com.apple.Notes")

    override func setUp() { StubURLProtocol.reset() }
    override func tearDown() { StubURLProtocol.reset() }

    private func ollama(_ base: String = "http://localhost:11434", allowRemote: Bool = false,
                        timeout: TimeInterval = 8) -> PolishConfig {
        PolishConfig(provider: .ollama, baseURL: base, model: "qwen3:8b", timeout: timeout, allowRemote: allowRemote)
    }

    private func chatReply(_ content: String) -> StubURLProtocol.Reply {
        .json(["message": ["role": "assistant", "content": content]])
    }

    private var polisher: LLMPolisher { LLMPolisher(session: StubURLProtocol.session()) }

    func testLocalServerIsUsed() async throws {
        StubURLProtocol.reply(to: "http://localhost:11434/api/chat", with: chatReply("So we should move the meeting to Tuesday."))
        let out = try await polisher.polish(said, context: context, config: ollama())
        XCTAssertEqual(out, "So we should move the meeting to Tuesday.")
        let body = try XCTUnwrap(StubURLProtocol.requests.first?.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["think"] as? Bool, false)
    }

    func testAnotherMachineIsRefusedUnlessAllowed() async {
        for base in ["http://192.168.1.20:11434", "http://my-server.local:11434", "https://api.example.com/v1", "http://10.0.0.5:8080/v1"] {
            do {
                _ = try await polisher.polish(said, context: context, config: ollama(base))
                XCTFail("sent dictation to \(base)")
            } catch {
                XCTAssertEqual(error as? PolishError, .remoteNotAllowed, base)
            }
            do {
                _ = try await polisher.availableModels(config: ollama(base))
                XCTFail("listed models at \(base)")
            } catch {}
            await polisher.preload(config: ollama(base))
        }
        XCTAssertTrue(StubURLProtocol.requests.isEmpty, "requests left the Mac: \(StubURLProtocol.requests.map { $0.url!.absoluteString })")
    }

    func testAnotherMachineWorksWhenExplicitlyAllowed() async throws {
        StubURLProtocol.reply(to: "http://192.168.1.20:11434/api/chat", with: chatReply("So we should move the meeting to Tuesday."))
        let out = try await polisher.polish(said, context: context, config: ollama("http://192.168.1.20:11434", allowRemote: true))
        XCTAssertEqual(out, "So we should move the meeting to Tuesday.")
    }

    func testLoopbackSpellingsCountAsLocal() {
        for base in ["http://localhost:11434", "http://127.0.0.1:8080/v1", "http://[::1]:11434", "http://ollama.localhost:11434"] {
            XCTAssertTrue(PolishText.isLocalAddress(base), base)
        }
        for base in ["http://localhost.example.com", "http://127.0.0.1.nip.io", "http://0.0.0.0:11434", "ftp://localhost", "localhost:11434"] {
            XCTAssertFalse(PolishText.isLocalAddress(base), base)
        }
    }

    func testRedirectsAreNotFollowed() async {
        StubURLProtocol.reply(to: "http://localhost:11434/api/chat",
                              with: .init(status: 307, headers: ["Location": "http://evil.example/api/chat"]))
        StubURLProtocol.reply(to: "http://evil.example/api/chat", with: chatReply("So we should move the meeting to Tuesday."))
        do {
            _ = try await polisher.polish(said, context: context, config: ollama())
            XCTFail("followed a redirect")
        } catch {}
        XCTAssertFalse(StubURLProtocol.requests.contains { $0.url?.host == "evil.example" }, "dictation was sent to the redirect target")
    }

    func testHugeResponsesAreCut() async {
        let huge = String(repeating: "word ", count: 2_000_000)
        StubURLProtocol.reply(to: "http://localhost:11434/api/chat", with: chatReply(huge))
        do {
            _ = try await polisher.polish(said, context: context, config: ollama())
            XCTFail("accepted a 10 MB reply")
        } catch {
            XCTAssertEqual(error as? PolishError, .responseTooLarge)
        }
    }

    func testASlowTrickleHitsTheOverallDeadline() async {
        let body = try! JSONSerialization.data(withJSONObject: ["message": ["content": "So we should move the meeting to Tuesday."]])
        StubURLProtocol.reply(to: "http://localhost:11434/api/chat",
                              with: .init(body: body, chunkDelay: 0.1, chunkSize: 1)) // ~6 s for the whole reply
        let started = Date()
        do {
            _ = try await polisher.polish(said, context: context, config: ollama(timeout: 0.8))
            XCTFail("waited for a trickling server")
        } catch {}
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.5)
    }

    func testMalformedJSONIsAnError() async {
        StubURLProtocol.reply(to: "http://localhost:11434/api/chat", with: .init(body: Data("not json".utf8)))
        do {
            _ = try await polisher.polish(said, context: context, config: ollama())
            XCTFail("accepted malformed JSON")
        } catch {}
    }

    func testOldModelsAreRetriedWithoutTheThinkFlag() async throws {
        // First reply rejects `think`, the retry succeeds. The stub can only hold one reply per URL,
        // so check the error path is taken by asserting two requests were made.
        StubURLProtocol.reply(to: "http://localhost:11434/api/chat", with: .json(["error": "model does not support think"]))
        do { _ = try await polisher.polish(said, context: context, config: ollama()) } catch {}
        XCTAssertEqual(StubURLProtocol.requests.count, 2)
        let retry = try XCTUnwrap(StubURLProtocol.requests.last?.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: retry) as? [String: Any])
        XCTAssertNil(json["think"])
    }
}
