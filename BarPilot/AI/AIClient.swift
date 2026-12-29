//
//  AIClient.swift
//  BarPilot
//
//  OpenAI Chat Completions compatible streaming client backed by URLSession,
//  supporting reasoning-model thinking events and local endpoints (e.g. Ollama).
//

import Foundation

struct AIConfig: Equatable {
    static let defaultBaseURL = "https://api.openai.com/v1"
    static let defaultModel = "gpt-4o-mini"
    static let defaultSystemPrompt = "You are a concise, helpful macOS assistant. Return clean, directly usable output."

    let baseURL: String
    let model: String
    let systemPrompt: String

    var chatCompletionsURL: URL? {
        let trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }

        let normalizedPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if normalizedPath == "chat/completions" || normalizedPath.hasSuffix("/chat/completions") {
            return url
        }
        return url.appendingPathComponent("chat").appendingPathComponent("completions")
    }

    /// True for loopback endpoints (e.g. Ollama on localhost / 127.0.0.1) where API keys are optional.
    var isLocalEndpoint: Bool {
        guard let host = chatCompletionsURL?.host?.lowercased() else { return false }
        return host == "localhost" || host == "127.0.0.1" || host == "::1"
    }
}

enum AIClientError: LocalizedError, Equatable {
    case missingAPIKey
    case invalidBaseURL
    case missingModel
    case httpError(statusCode: Int, message: String?)
    case networkError(String)
    case emptyResponse
    case cancelled

    var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return NSLocalizedString("Missing API key.", bundle: L10n.bundle, comment: "AI client error")
        case .invalidBaseURL:
            return NSLocalizedString("Invalid AI base URL.", bundle: L10n.bundle, comment: "AI client error")
        case .missingModel:
            return NSLocalizedString("Missing model ID.", bundle: L10n.bundle, comment: "AI client error")
        case let .httpError(statusCode, message):
            if let message, !message.isEmpty {
                let format = NSLocalizedString("AI request failed (HTTP %d): %@", bundle: L10n.bundle, comment: "AI client error")
                return String(format: format, statusCode, message)
            }
            let format = NSLocalizedString("AI request failed (HTTP %d).", bundle: L10n.bundle, comment: "AI client error")
            return String(format: format, statusCode)
        case let .networkError(message):
            return message
        case .emptyResponse:
            return NSLocalizedString("The AI server returned an empty response.", bundle: L10n.bundle, comment: "AI client error")
        case .cancelled:
            return NSLocalizedString("Request cancelled.", bundle: L10n.bundle, comment: "AI client error")
        }
    }
}

protocol AICancellable: AnyObject {
    func cancel()
}

struct SSEStreamParser {
    enum Event: Equatable {
        case thinking
        case delta(String)
        case done
    }

    private static let maxFallbackBytes = 256 * 1024
    private static let maxErrorMessageChars = 512

    private var buffer = Data()
    private var sawSSELine = false
    private var rawFallback = Data()

    mutating func append(_ chunk: Data) -> [Event] {
        if !sawSSELine && rawFallback.count < Self.maxFallbackBytes {
            let remaining = Self.maxFallbackBytes - rawFallback.count
            rawFallback.append(chunk.prefix(remaining))
        }

        buffer.append(chunk)
        var events: [Event] = []
        var offset = buffer.startIndex
        while let newlineIndex = buffer[offset...].firstIndex(of: 0x0A) {
            let lineData = Data(buffer[offset ..< newlineIndex])
            offset = buffer.index(after: newlineIndex)
            let parsed = Self.parseLine(lineData)
            if parsed.isSSE {
                sawSSELine = true
                if !rawFallback.isEmpty {
                    rawFallback.removeAll(keepingCapacity: false)
                }
            }
            events.append(contentsOf: parsed.events)
        }
        if offset > buffer.startIndex {
            buffer.removeSubrange(buffer.startIndex ..< offset)
        }
        return events
    }

    mutating func finish() -> [Event] {
        var events: [Event] = []
        if !buffer.isEmpty {
            let trailing = buffer
            buffer.removeAll(keepingCapacity: false)
            let parsed = Self.parseLine(trailing)
            if parsed.isSSE {
                sawSSELine = true
                rawFallback.removeAll(keepingCapacity: false)
            }
            events.append(contentsOf: parsed.events)
        }

        if !events.isEmpty {
            return events
        }
        // Fallback for servers that return a non-streaming JSON body (single-line, trailing newline, or pretty-printed).
        if !sawSSELine && !rawFallback.isEmpty {
            let fallback = rawFallback
            rawFallback.removeAll(keepingCapacity: false)
            if let content = Self.extractContent(from: fallback), !content.isEmpty {
                return [.delta(content), .done]
            }
        }
        return []
    }

    private static func parseLine(_ data: Data) -> (isSSE: Bool, events: [Event]) {
        guard var line = String(data: data, encoding: .utf8) else { return (false, []) }
        if line.hasSuffix("\r") {
            line.removeLast()
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("data:") else { return (false, []) }

        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty else { return (true, []) }
        if payload == "[DONE]" {
            return (true, [.done])
        }
        let parsed = parseChoicePayload(from: Data(payload.utf8))
        if let content = parsed.content, !content.isEmpty {
            return (true, [.delta(content)])
        }
        if parsed.hasReasoning {
            return (true, [.thinking])
        }
        return (true, [])
    }

    private static func parseChoicePayload(from data: Data) -> (content: String?, hasReasoning: Bool) {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let first = choices.first else {
            return (nil, false)
        }
        if let delta = first["delta"] as? [String: Any] {
            let content = delta["content"] as? String
            let reasoning = (delta["reasoning_content"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (delta["reasoning"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return (content, reasoning != nil)
        }
        if let message = first["message"] as? [String: Any],
           let content = message["content"] as? String {
            return (content, false)
        }
        return (nil, false)
    }

    static func extractContent(from data: Data) -> String? {
        parseChoicePayload(from: data).content
    }

    static func hasReasoningContent(in data: Data) -> Bool {
        parseChoicePayload(from: data).hasReasoning
    }

    static func extractErrorMessage(from data: Data) -> String? {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let error = object["error"] as? [String: Any], let message = error["message"] as? String {
                return message
            }
            if let message = object["message"] as? String {
                return message
            }
        }
        guard let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        if raw.count > maxErrorMessageChars {
            return String(raw.prefix(maxErrorMessageChars)) + "…"
        }
        return raw
    }
}

final class AIClient {
    static let shared = AIClient()

    private let sessionConfiguration: URLSessionConfiguration

    init(sessionConfiguration: URLSessionConfiguration = .default) {
        self.sessionConfiguration = sessionConfiguration
    }

    private func makeRequest(
        config: AIConfig,
        apiKey: String,
        body: [String: Any],
        timeout: TimeInterval,
        accept: String? = nil
    ) -> Result<URLRequest, AIClientError> {
        guard let endpoint = config.chatCompletionsURL else { return .failure(.invalidBaseURL) }
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedKey.isEmpty && !config.isLocalEndpoint {
            return .failure(.missingAPIKey)
        }
        let trimmedModel = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else { return .failure(.missingModel) }

        var payload = body
        payload["model"] = trimmedModel
        guard let bodyData = try? JSONSerialization.data(withJSONObject: payload) else {
            return .failure(.networkError("Failed to encode request payload."))
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        if !trimmedKey.isEmpty {
            request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        request.httpBody = bodyData
        return .success(request)
    }

    @discardableResult
    func streamChat(
        config: AIConfig,
        apiKey: String,
        prompt: String,
        inputText: String,
        onThinking: (() -> Void)? = nil,
        onDelta: @escaping (String) -> Void,
        onComplete: @escaping (Result<String, AIClientError>) -> Void
    ) -> AICancellable {
        var messages: [[String: String]] = []
        let systemPrompt = config.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !systemPrompt.isEmpty {
            messages.append(["role": "system", "content": systemPrompt])
        }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let userContent = trimmedPrompt.isEmpty ? inputText : "\(trimmedPrompt)\n\n\(inputText)"
        messages.append(["role": "user", "content": userContent])

        let request: URLRequest
        switch makeRequest(config: config, apiKey: apiKey, body: ["stream": true, "messages": messages], timeout: 60, accept: "text/event-stream") {
        case let .success(built): request = built
        case let .failure(error): return ImmediateFailure(error: error, completion: onComplete)
        }

        let streaming = StreamingRequest(
            request: request,
            configuration: sessionConfiguration,
            onThinking: onThinking,
            onDelta: onDelta,
            onComplete: onComplete
        )
        streaming.start()
        return streaming
    }

    @discardableResult
    func testConnection(
        config: AIConfig,
        apiKey: String,
        completion: @escaping (Result<Void, AIClientError>) -> Void
    ) -> AICancellable {
        let body: [String: Any] = [
            "stream": false,
            "max_tokens": 1,
            "messages": [["role": "user", "content": "ping"]],
        ]
        let request: URLRequest
        switch makeRequest(config: config, apiKey: apiKey, body: body, timeout: 20) {
        case let .success(built): request = built
        case let .failure(error): return ImmediateFailure(error: error, completion: completion)
        }

        let session = URLSession(configuration: sessionConfiguration.copy() as! URLSessionConfiguration)
        let handle = TaskCancellable(session: session)
        let task = session.dataTask(with: request) { data, response, error in
            defer { session.finishTasksAndInvalidate() }
            if let urlError = error as? URLError, urlError.code == .cancelled {
                DispatchQueue.main.async { completion(.failure(.cancelled)) }
                return
            }
            if let error {
                DispatchQueue.main.async { completion(.failure(.networkError(error.localizedDescription))) }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                DispatchQueue.main.async { completion(.failure(.networkError("Invalid server response."))) }
                return
            }
            guard (200 ... 299).contains(http.statusCode) else {
                let message = data.flatMap { SSEStreamParser.extractErrorMessage(from: $0) }
                DispatchQueue.main.async { completion(.failure(.httpError(statusCode: http.statusCode, message: message))) }
                return
            }
            DispatchQueue.main.async { completion(.success(())) }
        }
        handle.task = task
        task.resume()
        return handle
    }
}

private final class ImmediateFailure<Value>: AICancellable {
    private let lock = NSLock()
    private var isCancelled = false

    init(error: AIClientError, completion: @escaping (Result<Value, AIClientError>) -> Void) {
        DispatchQueue.main.async {
            self.lock.lock()
            let cancelled = self.isCancelled
            self.lock.unlock()
            guard !cancelled else { return }
            completion(.failure(error))
        }
    }

    func cancel() {
        lock.lock()
        isCancelled = true
        lock.unlock()
    }
}

private final class TaskCancellable: AICancellable {
    private let session: URLSession
    weak var task: URLSessionTask?

    init(session: URLSession) {
        self.session = session
    }

    func cancel() {
        task?.cancel()
        session.invalidateAndCancel()
    }
}

private final class StreamingRequest: NSObject, URLSessionDataDelegate, AICancellable {
    private static let maxErrorBodyBytes = 16_384

    private let request: URLRequest
    private let configuration: URLSessionConfiguration
    private let onThinking: (() -> Void)?
    private let onDelta: (String) -> Void
    private let onComplete: (Result<String, AIClientError>) -> Void

    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var statusCode: Int = 0
    private var errorBody = Data()
    private var parser = SSEStreamParser()
    private var accumulated = ""
    private var emittedThinking = false
    private var finished = false
    private var cancelled = false

    private var isHTTPErrorStatus: Bool {
        statusCode != 0 && !(200 ... 299).contains(statusCode)
    }

    private func isCancelled() -> Bool {
        lock.lock()
        let flag = cancelled
        lock.unlock()
        return flag
    }

    init(
        request: URLRequest,
        configuration: URLSessionConfiguration,
        onThinking: (() -> Void)?,
        onDelta: @escaping (String) -> Void,
        onComplete: @escaping (Result<String, AIClientError>) -> Void
    ) {
        self.request = request
        self.configuration = configuration.copy() as! URLSessionConfiguration
        self.onThinking = onThinking
        self.onDelta = onDelta
        self.onComplete = onComplete
    }

    func start() {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        lock.lock()
        self.session = session
        self.task = task
        lock.unlock()
        task.resume()
    }

    func cancel() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        cancelled = true
        let activeTask = task
        let activeSession = session
        task = nil
        session = nil
        lock.unlock()

        activeTask?.cancel()
        activeSession?.invalidateAndCancel()
        DispatchQueue.main.async {
            self.onComplete(.failure(.cancelled))
        }
    }

    func urlSession(_: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        lock.lock()
        if let http = response as? HTTPURLResponse {
            statusCode = http.statusCode
        }
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_: URLSession, dataTask _: URLSessionDataTask, didReceive data: Data) {
        var deltas: [String] = []
        var shouldNotifyThinking = false
        var sawDone = false

        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        if isHTTPErrorStatus {
            let remaining = Self.maxErrorBodyBytes - errorBody.count
            if remaining > 0 {
                errorBody.append(data.prefix(remaining))
            }
            lock.unlock()
            return
        }
        let events = parser.append(data)
        for event in events {
            switch event {
            case .thinking:
                if accumulated.isEmpty && !emittedThinking {
                    emittedThinking = true
                    shouldNotifyThinking = true
                }
            case let .delta(chunk):
                accumulated.append(chunk)
                deltas.append(chunk)
            case .done:
                sawDone = true
            }
        }
        lock.unlock()

        if shouldNotifyThinking, let onThinking {
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isCancelled() else { return }
                onThinking()
            }
        }
        if !deltas.isEmpty {
            let combined = deltas.joined()
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isCancelled() else { return }
                self.onDelta(combined)
            }
        }
        if sawDone {
            finishSuccessfully(closeConnection: true)
        }
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: Error?) {
        if let urlError = error as? URLError, urlError.code == .cancelled {
            cancel()
            return
        }
        if let error {
            complete(with: .failure(.networkError(error.localizedDescription)))
            return
        }

        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        if isHTTPErrorStatus {
            let message = SSEStreamParser.extractErrorMessage(from: errorBody)
            let code = statusCode
            lock.unlock()
            complete(with: .failure(.httpError(statusCode: code, message: message)))
            return
        }
        let trailingEvents = parser.finish()
        var trailingDeltas: [String] = []
        for event in trailingEvents {
            if case let .delta(chunk) = event {
                accumulated.append(chunk)
                trailingDeltas.append(chunk)
            }
        }
        lock.unlock()

        if !trailingDeltas.isEmpty {
            let combined = trailingDeltas.joined()
            DispatchQueue.main.async {
                self.onDelta(combined)
            }
        }
        finishSuccessfully()
    }

    private func finishSuccessfully(closeConnection: Bool = false) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let output = accumulated
        let activeTask = task
        let activeSession = session
        session = nil
        task = nil
        lock.unlock()

        if closeConnection {
            activeTask?.cancel()
            activeSession?.invalidateAndCancel()
        } else {
            activeSession?.finishTasksAndInvalidate()
        }
        DispatchQueue.main.async {
            if output.isEmpty {
                self.onComplete(.failure(.emptyResponse))
            } else {
                self.onComplete(.success(output))
            }
        }
    }

    private func complete(with result: Result<String, AIClientError>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let activeSession = session
        session = nil
        task = nil
        lock.unlock()

        activeSession?.finishTasksAndInvalidate()
        DispatchQueue.main.async {
            self.onComplete(result)
        }
    }
}
