import Foundation

/// Serves canned HTTP responses inside the test process, so network code is tested without
/// opening a socket (which would also trigger macOS's Local Network prompt).
public final class StubURLProtocol: URLProtocol {
    public struct Reply {
        public var status: Int
        public var body: Data
        public var headers: [String: String]
        /// Seconds between chunks; with `chunkSize` this simulates a server that trickles.
        public var chunkDelay: TimeInterval
        public var chunkSize: Int

        public init(status: Int = 200, body: Data = Data(), headers: [String: String] = [:],
                    chunkDelay: TimeInterval = 0, chunkSize: Int = .max) {
            self.status = status
            self.body = body
            self.headers = headers
            self.chunkDelay = chunkDelay
            self.chunkSize = chunkSize
        }

        public static func json(_ object: Any, status: Int = 200) -> Reply {
            Reply(status: status, body: try! JSONSerialization.data(withJSONObject: object),
                  headers: ["Content-Type": "application/json"])
        }
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var replies: [String: Reply] = [:]
    nonisolated(unsafe) private static var recorded: [URLRequest] = []
    private var stopped = false

    public static func reset() {
        lock.lock(); replies = [:]; recorded = []; lock.unlock()
    }

    public static func reply(to url: String, with reply: Reply) {
        lock.lock(); replies[url] = reply; lock.unlock()
    }

    public static var requests: [URLRequest] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    public static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return config
    }

    public static func session() -> URLSession { URLSession(configuration: configuration()) }

    override public class func canInit(with request: URLRequest) -> Bool { true }
    override public class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override public func startLoading() {
        Self.lock.lock()
        var stored = request
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(buffer, count: n)
            }
            stream.close()
            stored.httpBody = data
        }
        Self.recorded.append(stored)
        let reply = Self.replies[request.url?.absoluteString ?? ""] ?? Reply(status: 404)
        Self.lock.unlock()

        var headers = reply.headers
        headers["Content-Length"] = headers["Content-Length"] ?? "\(reply.body.count)"
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: "HTTP/1.1",
                                       headerFields: headers)!
        if (300..<400).contains(reply.status), let location = headers["Location"], let target = URL(string: location) {
            var next = request
            next.url = target
            client?.urlProtocol(self, wasRedirectedTo: next, redirectResponse: response)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if reply.chunkDelay <= 0 {
            client?.urlProtocol(self, didLoad: reply.body)
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        DispatchQueue.global().async { [weak self] in
            var offset = 0
            while offset < reply.body.count {
                Thread.sleep(forTimeInterval: reply.chunkDelay)
                guard let self, !self.stopped else { return }
                let end = min(reply.body.count, offset + reply.chunkSize)
                self.client?.urlProtocol(self, didLoad: reply.body.subdata(in: offset..<end))
                offset = end
            }
            guard let self, !self.stopped else { return }
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }

    override public func stopLoading() { stopped = true }
}
