//
//  AIClient.swift
//  BarPilot
//
//  OpenAI Chat Completions compatible streaming client backed by URLSession.
//

import Foundation

struct AIConfig: Equatable {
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
        if normalizedPath.hasSuffix("chat/completions") {
            return url
        }
        return url.appendingPathComponent("chat").appendingPathComponent("completions")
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
        case delta(String)
        case done
    }

    private var buffer = Data()

    mutating func append(_ chunk: Data) -> [Event] {
        buffer.append(chunk)
        var events: [Event] = []
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let lineData = Data(buffer[..<newlineIndex])
            buffer.removeSubrange(...newlineIndex)
            events.append(contentsOf: Self.parseLine(lineData))
        }
        return events
    }

    mutating func finish() -> [Event] {
        guard !buffer.isEmpty else { return [] }
        let trailing = buffer
        buffer.removeAll(keepingCapacity: false)

        let sseEvents = Self.parseLine(trailing)
        if !sseEvents.isEmpty {
            return sseEvents
        }
        // Fallback for servers that return a single non-streaming JSON body.
        if let content = Self.extractContent(from: trailing), !content.isEmpty {
            return [.delta(content), .done]
        }
        return []
    }

    private static func parseLine(_ data: Data) -> [Event] {
        guard var line = String(data: data, encoding: .utf8) else { return [] }
        if line.hasSuffix("\r") {
            line.removeLast()
        }
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("data:") else { return [] }

        let payload = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty else { return [] }
        if payload == "[DONE]" {
            return [.done]
        }
        if let content = extractContent(from: Data(payload.utf8)), !content.isEmpty {
            return [.delta(content)]
        }
        return []
    }

    static func extractContent(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let first = choices.first else {
            return nil
        }
        if let delta = first["delta"] as? [String: Any],
           let content = delta["content"] as? String {
            return content
        }
        if let message = first["message"] as? [String: Any],
           let content = message["content"] as? String {
            return content
        }
        return nil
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
        let raw = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (raw?.isEmpty == false) ? raw : nil
    }
}

final class AIClient {
    static let shared = AIClient()

    private let sessionConfiguration: URLSessionConfiguration

    init(sessionConfiguration: URLSessionConfiguration = .default) {
        self.sessionConfiguration = sessionConfiguration
    }

    @discardableResult
    func streamChat(
        config: AIConfig,
        apiKey: String,
        prompt: String,
        inputText: String,
        onDelta: @escaping (String) -> Void,
        onComplete: @escaping (Result<String, AIClientError>) -> Void
    ) -> AICancellable {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return ImmediateCompletion(error: .missingAPIKey, onComplete: onComplete)
        }
        guard let endpoint = config.chatCompletionsURL else {
            return ImmediateCompletion(error: .invalidBaseURL, onComplete: onComplete)
        }
        let trimmedModel = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            return ImmediateCompletion(error: .missingModel, onComplete: onComplete)
        }

        var messages: [[String: String]] = []
        let systemPrompt = config.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !systemPrompt.isEmpty {
            messages.append(["role": "system", "content": systemPrompt])
        }
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let userContent = trimmedPrompt.isEmpty ? inputText : "\(trimmedPrompt)\n\n\(inputText)"
        messages.append(["role": "user", "content": userContent])

        let body: [String: Any] = [
            "model": trimmedModel,
            "stream": true,
            "messages": messages,
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            return ImmediateCompletion(error: .networkError("Failed to encode request payload."), onComplete: onComplete)
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = bodyData

        let streaming = StreamingRequest(
            request: request,
            configuration: sessionConfiguration,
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
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            return ImmediateVoidCompletion(error: .missingAPIKey, completion: completion)
        }
        guard let endpoint = config.chatCompletionsURL else {
            return ImmediateVoidCompletion(error: .invalidBaseURL, completion: completion)
        }
        let trimmedModel = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            return ImmediateVoidCompletion(error: .missingModel, completion: completion)
        }

        let body: [String: Any] = [
            "model": trimmedModel,
            "stream": false,
            "max_tokens": 1,
            "messages": [["role": "user", "content": "ping"]],
        ]
        guard let bodyData = try? JSONSerialization.data(withJSONObject: body) else {
            return ImmediateVoidCompletion(error: .networkError("Failed to encode request payload."), completion: completion)
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = bodyData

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

private final class ImmediateCompletion: AICancellable {
    init(error: AIClientError, onComplete: @escaping (Result<String, AIClientError>) -> Void) {
        DispatchQueue.main.async { onComplete(.failure(error)) }
    }
    func cancel() {}
}

private final class ImmediateVoidCompletion: AICancellable {
    init(error: AIClientError, completion: @escaping (Result<Void, AIClientError>) -> Void) {
        DispatchQueue.main.async { completion(.failure(error)) }
    }
    func cancel() {}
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
    private let request: URLRequest
    private let configuration: URLSessionConfiguration
    private let onDelta: (String) -> Void
    private let onComplete: (Result<String, AIClientError>) -> Void

    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var statusCode: Int = 0
    private var errorBody = Data()
    private var parser = SSEStreamParser()
    private var accumulated = ""
    private var finished = false

    init(
        request: URLRequest,
        configuration: URLSessionConfiguration,
        onDelta: @escaping (String) -> Void,
        onComplete: @escaping (Result<String, AIClientError>) -> Void
    ) {
        self.request = request
        self.configuration = configuration.copy() as! URLSessionConfiguration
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
        var sawDone = false

        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        if statusCode >= 400 {
            errorBody.append(data)
            lock.unlock()
            return
        }
        let events = parser.append(data)
        for event in events {
            switch event {
            case let .delta(chunk):
                accumulated.append(chunk)
                deltas.append(chunk)
            case .done:
                sawDone = true
            }
        }
        lock.unlock()

        if !deltas.isEmpty {
            let combined = deltas.joined()
            DispatchQueue.main.async {
                self.onDelta(combined)
            }
        }
        if sawDone {
            finishSuccessfully()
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
        if statusCode >= 400 {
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

    private func finishSuccessfully() {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let output = accumulated
        let activeSession = session
        session = nil
        task = nil
        lock.unlock()

        activeSession?.finishTasksAndInvalidate()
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
