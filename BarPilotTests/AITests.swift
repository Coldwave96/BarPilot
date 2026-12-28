import AppKit
import Combine
import XCTest

private final class MockAIURLProtocol: URLProtocol {
    static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    static var lastRequest: URLRequest?
    static var lastRequestBody: Data?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lastRequest = request
        if let body = request.httpBody {
            Self.lastRequestBody = body
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            Self.lastRequestBody = data
        }

        do {
            guard let handler = Self.handler else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private final class SpyFloatingPanel: AIFloatingPanelControlling {
    var notices: [(title: String, message: String)] = []
    var startedTitles: [String] = []
    var deltas: [String] = []
    var didFinish = false
    var failureMessage: String?

    func showNotice(title: String, message: String, iconName _: String?, autoDismissAfter _: TimeInterval) {
        notices.append((title, message))
    }

    func beginStreaming(title: String, iconName _: String?, onCancel _: @escaping () -> Void) {
        startedTitles.append(title)
    }

    func appendDelta(_ text: String) {
        deltas.append(text)
    }

    func finishStreaming() {
        didFinish = true
    }

    func failStreaming(message: String) {
        failureMessage = message
    }
}

private final class StubCancellable: AICancellable {
    var cancelled = false
    func cancel() { cancelled = true }
}

final class AITests: XCTestCase {
    private var cancellables: Set<AnyCancellable> = []

    override func tearDown() {
        cancellables.removeAll()
        MockAIURLProtocol.handler = nil
        MockAIURLProtocol.lastRequest = nil
        MockAIURLProtocol.lastRequestBody = nil
        super.tearDown()
    }

    func testAIConfigURLNormalization() {
        XCTAssertEqual(
            AIConfig(baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini", systemPrompt: "").chatCompletionsURL?.absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        XCTAssertEqual(
            AIConfig(baseURL: "https://proxy.example.com/v1/", model: "m", systemPrompt: "").chatCompletionsURL?.absoluteString,
            "https://proxy.example.com/v1/chat/completions"
        )
        XCTAssertEqual(
            AIConfig(baseURL: "https://proxy.example.com/v1/chat/completions", model: "m", systemPrompt: "").chatCompletionsURL?.absoluteString,
            "https://proxy.example.com/v1/chat/completions"
        )
        XCTAssertNil(AIConfig(baseURL: "not a url", model: "m", systemPrompt: "").chatCompletionsURL)
        XCTAssertNil(AIConfig(baseURL: "ftp://example.com/v1", model: "m", systemPrompt: "").chatCompletionsURL)
    }

    func testSSEStreamParserMultiChunkUTF8AndFallback() {
        var parser = SSEStreamParser()
        let chunk1 = Data("data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}\n\nda".utf8)
        let chunk2 = Data("ta: {\"choices\":[{\"delta\":{\"content\":\"世界\"}}]}\r\ndata: [DONE]\n".utf8)

        XCTAssertEqual(parser.append(chunk1), [.delta("你好")])
        XCTAssertEqual(parser.append(chunk2), [.delta("世界"), .done])
        XCTAssertEqual(parser.finish(), [])

        var fallbackParser = SSEStreamParser()
        let jsonBody = Data(#"{"choices":[{"message":{"content":"full response"}}]}"#.utf8)
        XCTAssertEqual(fallbackParser.append(jsonBody), [])
        XCTAssertEqual(fallbackParser.finish(), [.delta("full response"), .done])
    }

    func testAIClientStreamChatAndHTTPError() throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockAIURLProtocol.self]
        let client = AIClient(sessionConfiguration: config)
        let aiConfig = AIConfig(baseURL: "https://mock.local/v1", model: "test-model", systemPrompt: "sys")

        let sse = """
        data: {"choices":[{"delta":{"content":"Hel"}}]}

        data: {"choices":[{"delta":{"content":"lo!"}}]}

        data: [DONE]

        """
        MockAIURLProtocol.handler = { req in
            let response = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!
            return (response, Data(sse.utf8))
        }

        var streamed = ""
        let doneExp = expectation(description: "stream completes")
        client.streamChat(
            config: aiConfig,
            apiKey: "sk-test-123",
            prompt: "Translate:",
            inputText: "Bonjour",
            onDelta: { streamed.append($0) },
            onComplete: { result in
                if case let .success(full) = result {
                    XCTAssertEqual(full, "Hello!")
                } else {
                    XCTFail("Expected success, got \(result)")
                }
                doneExp.fulfill()
            }
        )
        wait(for: [doneExp], timeout: 2.0)
        XCTAssertEqual(streamed, "Hello!")
        XCTAssertEqual(MockAIURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test-123")
        let body = try XCTUnwrap(MockAIURLProtocol.lastRequestBody)
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(decoded["model"] as? String, "test-model")
        XCTAssertEqual(decoded["stream"] as? Bool, true)

        // HTTP 401 error extraction
        MockAIURLProtocol.handler = { req in
            let response = HTTPURLResponse(url: req.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (response, Data(#"{"error":{"message":"Invalid key"}}"#.utf8))
        }
        let errExp = expectation(description: "http error")
        client.streamChat(
            config: aiConfig,
            apiKey: "bad-key",
            prompt: "Hi",
            inputText: "Text",
            onDelta: { _ in },
            onComplete: { result in
                guard case .failure(.httpError(statusCode: 401, message: "Invalid key")) = result else {
                    return XCTFail("Expected 401 Invalid key, got \(result)")
                }
                errExp.fulfill()
            }
        )
        wait(for: [errExp], timeout: 2.0)
    }

    func testAIKeychainStoreRoundTrip() throws {
        XCTAssertEqual(AIKeychainStore.defaultService, "com.coldwave96.BarPilot.ai")

        let service = "com.coldwave96.BarPilot.ai.test.\(UUID().uuidString)"
        let store = AIKeychainStore(service: service, account: "apiKey")
        defer { try? store.deleteAPIKey() }

        XCTAssertNil(store.loadAPIKey())
        try store.saveAPIKey("sk-initial-key")
        XCTAssertEqual(store.loadAPIKey(), "sk-initial-key")

        try store.saveAPIKey("sk-updated-key")
        XCTAssertEqual(store.loadAPIKey(), "sk-updated-key")

        try store.deleteAPIKey()
        XCTAssertNil(store.loadAPIKey())
    }

    func testSensitiveAppGuard() {
        XCTAssertNotNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.1password.1password", localizedName: "1Password"))
        XCTAssertNotNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.bitwarden.desktop", localizedName: "Bitwarden"))
        XCTAssertNotNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.apple.keychainaccess", localizedName: "Keychain Access"))
        XCTAssertNotNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.apple.Passwords", localizedName: "Passwords"))
        XCTAssertNotNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "org.keepassxc.keepassxc", localizedName: "KeePassXC"))

        XCTAssertNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.microsoft.VSCode", localizedName: "VS Code"))
        XCTAssertNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.apple.Safari", localizedName: "Safari"))
        XCTAssertNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.apple.Terminal", localizedName: "Terminal"))
    }

    func testAIActionRunnerSensitiveGuardRunsBeforeClipboard() {
        let store = StatusBusStore()
        let panel = SpyFloatingPanel()
        var clipboardRead = false
        var streamCalled = false

        let runner = AIActionRunner(
            store: store,
            panel: panel,
            frontmostBlockedApp: { "1Password" },
            readClipboard: {
                clipboardRead = true
                return "secret"
            },
            loadConfig: { AIConfig(baseURL: "https://example.com/v1", model: "m", systemPrompt: "") },
            loadAPIKey: { "sk-key" },
            streamChat: { _, _, _, _, _, _ in
                streamCalled = true
                return StubCancellable()
            }
        )

        runner.run(title: "翻译", prompt: "Translate:", iconName: "globe")
        XCTAssertFalse(clipboardRead, "Must NOT read clipboard when a sensitive app is active")
        XCTAssertFalse(streamCalled)
        XCTAssertEqual(panel.notices.count, 1)
        XCTAssertEqual(store.snapshot.state, .idle)
    }

    func testAIActionRunnerEmptyClipboardAndMissingKeyAndSuccessAndFailure() {
        let store = StatusBusStore(doneTTL: 4.0)
        let panel = SpyFloatingPanel()
        var streamCalled = false

        // Empty clipboard
        let emptyRunner = AIActionRunner(
            store: store,
            panel: panel,
            frontmostBlockedApp: { nil },
            readClipboard: { "   \n  " },
            loadConfig: { AIConfig(baseURL: "https://example.com/v1", model: "m", systemPrompt: "") },
            loadAPIKey: { "sk-key" },
            streamChat: { _, _, _, _, _, _ in
                streamCalled = true
                return StubCancellable()
            }
        )
        emptyRunner.run(title: "总结", prompt: "Summarize:", iconName: "text.alignleft")
        XCTAssertFalse(streamCalled)
        XCTAssertEqual(panel.notices.count, 1)
        XCTAssertEqual(store.snapshot.state, .idle)

        // Missing API key
        let missingKeyRunner = AIActionRunner(
            store: store,
            panel: panel,
            frontmostBlockedApp: { nil },
            readClipboard: { "hello" },
            loadConfig: { AIConfig(baseURL: "https://example.com/v1", model: "m", systemPrompt: "") },
            loadAPIKey: { nil },
            streamChat: { _, _, _, _, _, _ in StubCancellable() }
        )
        missingKeyRunner.run(title: "总结", prompt: "Summarize:", iconName: "text.alignleft")
        XCTAssertEqual(store.snapshot.state, .error)

        // Success stream transitions working -> done
        var capturedDelta: ((String) -> Void)?
        var capturedComplete: ((Result<String, AIClientError>) -> Void)?
        let okRunner = AIActionRunner(
            store: store,
            panel: panel,
            frontmostBlockedApp: { nil },
            readClipboard: { "hello world" },
            loadConfig: { AIConfig(baseURL: "https://example.com/v1", model: "m", systemPrompt: "") },
            loadAPIKey: { "sk-key" },
            streamChat: { _, _, _, _, onDelta, onComplete in
                capturedDelta = onDelta
                capturedComplete = onComplete
                return StubCancellable()
            }
        )
        okRunner.run(title: "润色", prompt: "Polish:", iconName: "wand.and.stars")
        XCTAssertEqual(store.snapshot.state, .working)
        capturedDelta?("Polished ")
        capturedDelta?("text")
        capturedComplete?(.success("Polished text"))
        XCTAssertEqual(panel.deltas, ["Polished ", "text"])
        XCTAssertTrue(panel.didFinish)
        XCTAssertEqual(store.snapshot.state, .done)

        // Failure stream transitions working -> error
        okRunner.run(title: "解释代码", prompt: "Explain:", iconName: "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(store.snapshot.state, .working)
        capturedComplete?(.failure(.networkError("timeout")))
        XCTAssertEqual(panel.failureMessage, "timeout")
        XCTAssertEqual(store.snapshot.state, .error)
    }

    func testAIFloatingPanelPropertiesCopyAndCancel() {
        let floating = AIFloatingPanel()
        XCTAssertEqual(floating.panel.level, .floating)
        XCTAssertTrue(floating.panel.styleMask.contains(.borderless))
        XCTAssertTrue(floating.panel.canBecomeKey)

        var cancelled = false
        floating.beginStreaming(title: "翻译", iconName: "globe") {
            cancelled = true
        }
        XCTAssertTrue(floating.isStreaming)
        floating.appendDelta("Hello ")
        floating.appendDelta("World")
        XCTAssertEqual(floating.currentText, "Hello World")

        let pasteboardName = NSPasteboard.Name("com.coldwave96.BarPilot.test.\(UUID().uuidString)")
        let pasteboard = NSPasteboard(name: pasteboardName)
        defer { pasteboard.releaseGlobally() }

        floating.copyCurrentText(to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "Hello World")

        floating.close()
        XCTAssertTrue(cancelled)
        XCTAssertFalse(floating.isStreaming)
    }
}
