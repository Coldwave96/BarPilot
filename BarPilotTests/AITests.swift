import AppKit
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
    var deltas: [String] = []
    var didFinish = false
    var failureMessage: String?

    func showNotice(title: String, message: String, iconName _: String?, autoDismissAfter _: TimeInterval) {
        notices.append((title, message))
    }

    func beginStreaming(title _: String, iconName _: String?, onCancel _: @escaping () -> Void) {}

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
    var onCancel: (() -> Void)?

    func cancel() {
        cancelled = true
        onCancel?()
    }
}

final class AITests: XCTestCase {
    override func tearDown() {
        MockAIURLProtocol.handler = nil
        MockAIURLProtocol.lastRequest = nil
        MockAIURLProtocol.lastRequestBody = nil
        super.tearDown()
    }

    private func makeRunner(
        store: StatusBusStore,
        panel: SpyFloatingPanel,
        blockedApp: @escaping () -> String? = { nil },
        clipboard: @escaping () -> String? = { "hello world" },
        apiKey: @escaping () -> String? = { "sk-key" },
        streamChat: @escaping AIActionRunner.StreamHandler = { _, _, _, _, _, _ in StubCancellable() }
    ) -> AIActionRunner {
        AIActionRunner(
            store: store,
            panel: panel,
            frontmostBlockedApp: blockedApp,
            readClipboard: clipboard,
            loadConfig: { AIConfig(baseURL: "https://example.com/v1", model: "m", systemPrompt: "") },
            loadAPIKey: apiKey,
            streamChat: streamChat
        )
    }

    func testAIConfigURLNormalizationAndKeychainDefaults() {
        XCTAssertEqual(AIKeychainStore.defaultService, "com.coldwave96.BarPilot.ai")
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

    func testSensitiveAppGuardBoundaryCases() {
        XCTAssertEqual(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.apple.keychainaccess", localizedName: "Keychain Access"), "Keychain Access")
        XCTAssertEqual(SensitiveAppGuard.blockedAppName(bundleIdentifier: "COM.APPLE.PASSWORDS", localizedName: ""), "COM.APPLE.PASSWORDS")
        XCTAssertEqual(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.1password.1password.helper", localizedName: "1Password"), "1Password")
        XCTAssertEqual(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.bitwarden.desktop", localizedName: "Bitwarden"), "Bitwarden")
        XCTAssertNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.microsoft.VSCode", localizedName: "VS Code"))
        XCTAssertNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: nil, localizedName: "Unknown"))
    }

    func testAIActionRunnerGuardsAndStreamTransitions() {
        let store = StatusBusStore(doneTTL: 4.0)
        let panel = SpyFloatingPanel()
        var clipboardRead = false
        var streamCalled = false

        // Sensitive app blocks before clipboard is read.
        let blockedRunner = makeRunner(
            store: store,
            panel: panel,
            blockedApp: { "1Password" },
            clipboard: {
                clipboardRead = true
                return "secret"
            },
            streamChat: { _, _, _, _, _, _ in
                streamCalled = true
                return StubCancellable()
            }
        )
        blockedRunner.run(title: "翻译", prompt: "Translate:", iconName: "globe")
        XCTAssertFalse(clipboardRead, "Must NOT read clipboard when a sensitive app is active")
        XCTAssertFalse(streamCalled)
        XCTAssertEqual(panel.notices.count, 1)
        XCTAssertEqual(store.snapshot.state, .idle)

        // Whitespace-only clipboard aborts without streaming.
        let emptyRunner = makeRunner(store: store, panel: panel, clipboard: { "   \n  " }, streamChat: { _, _, _, _, _, _ in
            streamCalled = true
            return StubCancellable()
        })
        emptyRunner.run(title: "总结", prompt: "Summarize:", iconName: "text.alignleft")
        XCTAssertFalse(streamCalled)
        XCTAssertEqual(panel.notices.count, 2)
        XCTAssertEqual(store.snapshot.state, .idle)

        // Missing API key reports error.
        let missingKeyRunner = makeRunner(store: store, panel: panel, apiKey: { nil })
        missingKeyRunner.run(title: "总结", prompt: "Summarize:", iconName: "text.alignleft")
        XCTAssertEqual(store.snapshot.state, .error)

        // Success stream transitions working -> done; failure transitions working -> error.
        var capturedDelta: ((String) -> Void)?
        var capturedComplete: ((Result<String, AIClientError>) -> Void)?
        let okRunner = makeRunner(store: store, panel: panel, streamChat: { _, _, _, _, onDelta, onComplete in
            capturedDelta = onDelta
            capturedComplete = onComplete
            return StubCancellable()
        })
        okRunner.run(title: "润色", prompt: "Polish:", iconName: "wand.and.stars")
        XCTAssertEqual(store.snapshot.state, .working)
        capturedDelta?("Polished ")
        capturedDelta?("text")
        capturedComplete?(.success("Polished text"))
        XCTAssertEqual(panel.deltas, ["Polished ", "text"])
        XCTAssertTrue(panel.didFinish)
        XCTAssertEqual(store.snapshot.state, .done)

        okRunner.run(title: "解释代码", prompt: "Explain:", iconName: "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(store.snapshot.state, .working)
        capturedComplete?(.failure(.networkError("timeout")))
        XCTAssertEqual(panel.failureMessage, "timeout")
        XCTAssertEqual(store.snapshot.state, .error)
    }

    func testAIActionRunnerStaleCancellationDoesNotClobberNewerRequest() {
        let store = StatusBusStore(doneTTL: 4.0)
        let panel = SpyFloatingPanel()
        var completions: [(Result<String, AIClientError>) -> Void] = []
        var requests: [StubCancellable] = []

        let runner = makeRunner(store: store, panel: panel, streamChat: { _, _, _, _, _, onComplete in
            let token = StubCancellable()
            requests.append(token)
            completions.append(onComplete)
            return token
        })

        runner.run(title: "First", prompt: "P1", iconName: nil)
        runner.run(title: "Second", prompt: "P2", iconName: nil)
        XCTAssertTrue(requests[0].cancelled)
        XCTAssertFalse(requests[1].cancelled)
        XCTAssertEqual(store.snapshot.state, .working)

        // Stale failure/cancel from request 1 must not clobber request 2.
        completions[0](.failure(.cancelled))
        XCTAssertEqual(store.snapshot.state, .working)
        XCTAssertNil(panel.failureMessage)

        completions[1](.success("Second done"))
        XCTAssertTrue(panel.didFinish)
        XCTAssertEqual(store.snapshot.state, .done)
    }

    func testAIFloatingPanelPropertiesCopyNoticeAndCancel() {
        let floating = AIFloatingPanel()
        floating.activatesOnPresent = false
        XCTAssertEqual(floating.panel.level, .floating)
        XCTAssertTrue(floating.panel.styleMask.contains(.borderless))
        XCTAssertTrue(floating.panel.canBecomeKey)

        var cancelledCount = 0
        floating.beginStreaming(title: "翻译", iconName: "globe") {
            cancelledCount += 1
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

        // Showing a notice while streaming cancels the active stream.
        floating.showNotice(title: "Notice", message: "Stopped", iconName: nil, autoDismissAfter: 0)
        XCTAssertEqual(cancelledCount, 1)
        XCTAssertFalse(floating.isStreaming)

        floating.close()
        XCTAssertEqual(cancelledCount, 1)
    }
}
