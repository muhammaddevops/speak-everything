import Foundation
@_exported import SpeakText

/// Optional "make it read like I typed it" pass using a local, open-source LLM.
public final class LLMPolisher: @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public static var systemPrompt: String { PolishText.systemPrompt }

    static func userPrompt(_ text: String, context: PolishContext) -> String {
        PolishText.userPrompt(text, context: context)
    }

    /// A clean-up is a few hundred bytes; anything far bigger is not a clean-up.
    static let maxResponseBytes = 64 * 1024

    public func polish(_ text: String, context: PolishContext, config: PolishConfig) async throws -> String {
        try Self.checkAllowed(config)
        let messages: [[String: String]] = [
            ["role": "system", "content": PolishText.systemPrompt],
            ["role": "user", "content": PolishText.userPrompt(text, context: context)],
        ]
        let raw: String
        switch config.provider {
        case .ollama: raw = try await ollamaChat(messages: messages, config: config, think: false)
        case .openAICompatible: raw = try await openAIChat(messages: messages, config: config)
        }
        guard let cleaned = PolishText.sanitize(raw, original: text) else { throw PolishError.rejected }
        return cleaned
    }

    /// Loads the model into memory ahead of time so the first polish isn't slow.
    public func preload(config: PolishConfig) async {
        guard config.provider == .ollama, !config.model.isEmpty, (try? Self.checkAllowed(config)) != nil,
              let url = URL(string: PolishText.ollamaBase(config.baseURL) + "/api/generate") else { return }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["model": config.model, "keep_alive": "30m"])
        _ = try? await fetch(request, deadline: 60)
    }

    public func availableModels(config: PolishConfig) async throws -> [String] {
        try Self.checkAllowed(config)
        switch config.provider {
        case .ollama:
            guard let url = URL(string: PolishText.ollamaBase(config.baseURL) + "/api/tags") else { throw PolishError.badURL }
            let data = try await fetch(URLRequest(url: url, timeoutInterval: 4), deadline: 4)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let models = json?["models"] as? [[String: Any]] ?? []
            return models.compactMap { $0["name"] as? String }.sorted()
        case .openAICompatible:
            guard let url = URL(string: PolishText.trimSlash(config.baseURL) + "/models") else { throw PolishError.badURL }
            let data = try await fetch(URLRequest(url: url, timeoutInterval: 4), deadline: 4)
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let models = json?["data"] as? [[String: Any]] ?? []
            return models.compactMap { $0["id"] as? String }.sorted()
        }
    }

    // MARK: - Transport

    private func ollamaChat(messages: [[String: String]], config: PolishConfig, think: Bool?) async throws -> String {
        guard let url = URL(string: PolishText.ollamaBase(config.baseURL) + "/api/chat") else { throw PolishError.badURL }
        var body: [String: Any] = [
            "model": config.model,
            "messages": messages,
            "stream": false,
            "keep_alive": "30m",
            "options": ["temperature": 0.1],
        ]
        if let think { body["think"] = think }
        let json = try await postJSON(url: url, body: body, timeout: config.timeout)
        if let error = json["error"] as? String {
            // Older models reject the `think` flag; retry without it.
            if think != nil, error.lowercased().contains("think") {
                return try await ollamaChat(messages: messages, config: config, think: nil)
            }
            throw PolishError.server(error)
        }
        guard let message = json["message"] as? [String: Any], let content = message["content"] as? String else {
            throw PolishError.server("Unexpected response from Ollama.")
        }
        return content
    }

    private func openAIChat(messages: [[String: String]], config: PolishConfig) async throws -> String {
        guard let url = URL(string: PolishText.trimSlash(config.baseURL) + "/chat/completions") else { throw PolishError.badURL }
        let body: [String: Any] = [
            "model": config.model,
            "messages": messages,
            "temperature": 0.1,
            "stream": false,
        ]
        let json = try await postJSON(url: url, body: body, timeout: config.timeout)
        if let error = json["error"] as? [String: Any], let message = error["message"] as? String {
            throw PolishError.server(message)
        }
        guard let choices = json["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any],
              let content = message["content"] as? String else {
            throw PolishError.server("Unexpected response from the LLM server.")
        }
        return content
    }

    private func postJSON(url: URL, body: [String: Any], timeout: TimeInterval) async throws -> [String: Any] {
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await fetch(request, deadline: timeout)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw PolishError.server("The LLM server returned invalid JSON.")
        }
        return json
    }

    /// Dictations stay on this Mac unless the user allowed this server.
    static func checkAllowed(_ config: PolishConfig) throws {
        if !config.isLocal && !config.allowRemote { throw PolishError.remoteNotAllowed }
    }

    /// Fetches a response with an overall deadline (a server trickling bytes can't hold the
    /// dictation up), a size cap, and no redirects (a redirect could send the text elsewhere).
    private func fetch(_ request: URLRequest, deadline: TimeInterval) async throws -> Data {
        let session = session
        return try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                let (bytes, response) = try await session.bytes(for: request, delegate: NoRedirects.shared)
                if let http = response as? HTTPURLResponse, (300..<400).contains(http.statusCode) {
                    throw PolishError.server("The AI server tried to redirect the request elsewhere, which isn't allowed.")
                }
                var data = Data()
                for try await byte in bytes {
                    data.append(byte)
                    if data.count > Self.maxResponseBytes { throw PolishError.responseTooLarge }
                }
                return data
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(max(0.1, deadline) * 1_000_000_000))
                throw PolishError.timedOut
            }
            defer { group.cancelAll() }
            guard let data = try await group.next() else { throw PolishError.timedOut }
            return data
        }
    }

    /// What may be logged about a polish failure: never the server's own message, which can
    /// repeat what was dictated.
    public static func logDescription(_ error: Error) -> String {
        switch error {
        case PolishError.server: return "the AI server returned an error"
        case let error as PolishError: return error.localizedDescription
        case let error as URLError: return "network error \(error.code.rawValue)"
        default: return String(describing: type(of: error))
        }
    }

    // MARK: - Forwarders kept for callers and tests

    public static func sanitize(_ output: String, original: String) -> String? {
        PolishText.sanitize(output, original: original)
    }

    public static func wordCount(_ s: String) -> Int { PolishText.wordCount(s) }

    static func ollamaBase(_ base: String) -> String { PolishText.ollamaBase(base) }
}

/// Refuses every HTTP redirect.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let shared = NoRedirects()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
