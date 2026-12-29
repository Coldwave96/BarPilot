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
        } else {
            Self.lastRequestBody = nil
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

private final class StubKeychainStore: AIKeychainStoring {
    var keys: [String: String] = [:]
    var loadCount = 0

    private func resolve(_ account: String?) -> String {
        account ?? AIKeychainStore.defaultAccount
    }

    func saveAPIKey(_ apiKey: String, account: String?) throws {
        let acct = resolve(account)
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            keys.removeValue(forKey: acct)
        } else {
            keys[acct] = trimmed
        }
    }

    func loadAPIKey(account: String?) -> String? {
        loadCount += 1
        return keys[resolve(account)]
    }

    func hasAPIKey(account: String?) -> Bool {
        keys[resolve(account)] != nil
    }

    func deleteAPIKey(account: String?) throws {
        keys.removeValue(forKey: resolve(account))
    }
}

private final class SpyFloatingPanel: AIFloatingPanelControlling {
    var notices: [(title: String, message: String)] = []
    var deltas: [String] = []
    var thinkingCount = 0
    var didFinish = false
    var failureMessage: String?
    var lastAnchorRect: CGRect?
    var lastReposition: Bool?
    var lastOnStop: (() -> Void)?
    var lastOnRetry: (() -> Void)?

    func showNotice(title: String, message: String, iconName _: String?, autoDismissAfter _: TimeInterval, anchorRect: CGRect?) {
        notices.append((title, message))
        lastAnchorRect = anchorRect
    }

    func beginStreaming(
        title _: String,
        iconName _: String?,
        anchorRect: CGRect?,
        reposition: Bool,
        onStop: @escaping () -> Void,
        onRetry: @escaping () -> Void
    ) {
        lastAnchorRect = anchorRect
        lastReposition = reposition
        lastOnStop = onStop
        lastOnRetry = onRetry
    }

    func markThinking() {
        thinkingCount += 1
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

    private func makeHTTPResponse(for request: URLRequest, statusCode: Int, headers: [String: String]? = nil) throws -> HTTPURLResponse {
        let url = try XCTUnwrap(request.url)
        return try XCTUnwrap(HTTPURLResponse(url: url, statusCode: statusCode, httpVersion: nil, headerFields: headers))
    }

    private func makeMockClient() -> AIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockAIURLProtocol.self]
        return AIClient(sessionConfiguration: config)
    }

    private func makeRunner(
        store: StatusBusStore,
        panel: SpyFloatingPanel,
        blockedApp: @escaping () -> String? = { nil },
        selection: @escaping () -> SelectedTextSnapshot? = { nil },
        clipboard: @escaping () -> String? = { "hello world" },
        config: @escaping () -> AIConfig = { AIConfig(baseURL: "https://example.com/v1", model: "m", systemPrompt: "") },
        apiKey: @escaping () -> String? = { "sk-key" },
        streamChat: @escaping AIActionRunner.StreamHandler = { _, _, _, _, _, _, _ in StubCancellable() }
    ) -> AIActionRunner {
        AIActionRunner(
            store: store,
            panel: panel,
            frontmostBlockedApp: blockedApp,
            readSelection: selection,
            readClipboard: clipboard,
            loadConfig: config,
            loadAPIKey: apiKey,
            streamChat: streamChat
        )
    }

    // MARK: - Config & Positioning

    func testAIConfigURLNormalizationAndLocalEndpoint() {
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
        XCTAssertEqual(
            AIConfig(baseURL: "https://proxy.example.com/mychat/completions", model: "m", systemPrompt: "").chatCompletionsURL?.absoluteString,
            "https://proxy.example.com/mychat/completions/chat/completions"
        )
        XCTAssertNil(AIConfig(baseURL: "not a url", model: "m", systemPrompt: "").chatCompletionsURL)
        XCTAssertNil(AIConfig(baseURL: "ftp://example.com/v1", model: "m", systemPrompt: "").chatCompletionsURL)

        XCTAssertTrue(AIConfig(baseURL: "http://localhost:11434/v1", model: "llama3.2", systemPrompt: "").isLocalEndpoint)
        XCTAssertTrue(AIConfig(baseURL: "http://127.0.0.1:11434/v1", model: "llama3.2", systemPrompt: "").isLocalEndpoint)
        XCTAssertFalse(AIConfig(baseURL: "https://api.deepseek.com/v1", model: "deepseek-chat", systemPrompt: "").isLocalEndpoint)
    }

    func testSelectedTextQuartzToAppKitConversionAndPanelPositioning() {
        let converted = SelectedTextReader.convertQuartzRectToAppKit(
            CGRect(x: 100, y: 200, width: 120, height: 24),
            primaryScreenHeight: 900
        )
        XCTAssertEqual(converted, CGRect(x: 100, y: 676, width: 120, height: 24))
        XCTAssertNil(SelectedTextReader.convertQuartzRectToAppKit(.zero, primaryScreenHeight: 900))
        XCTAssertNil(SelectedTextReader.convertQuartzRectToAppKit(CGRect(x: 10, y: 10, width: 50, height: 20), primaryScreenHeight: 0))

        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = NSSize(width: 460, height: 280)
        let middleSelection = CGRect(x: 600, y: 500, width: 160, height: 24)
        let cursor = NSPoint(x: 500, y: 600)

        let below = AIPanelPositionCalculator.origin(
            placement: .belowSelection,
            panelSize: panelSize,
            selectionRect: middleSelection,
            cursorPoint: cursor,
            visibleFrame: visible
        )
        XCTAssertEqual(below, NSPoint(x: 450, y: 210))

        let lowSelection = CGRect(x: 600, y: 60, width: 160, height: 24)
        let flippedAbove = AIPanelPositionCalculator.origin(
            placement: .belowSelection,
            panelSize: panelSize,
            selectionRect: lowSelection,
            cursorPoint: cursor,
            visibleFrame: visible
        )
        XCTAssertEqual(flippedAbove.y, lowSelection.maxY + 10)

        let highSelection = CGRect(x: 600, y: 830, width: 160, height: 24)
        let flippedBelow = AIPanelPositionCalculator.origin(
            placement: .aboveSelection,
            panelSize: panelSize,
            selectionRect: highSelection,
            cursorPoint: cursor,
            visibleFrame: visible
        )
        XCTAssertEqual(flippedBelow.y, highSelection.minY - 10 - panelSize.height)

        let fallback = AIPanelPositionCalculator.origin(
            placement: .belowSelection,
            panelSize: panelSize,
            selectionRect: nil,
            cursorPoint: cursor,
            visibleFrame: visible
        )
        XCTAssertEqual(fallback, NSPoint(x: cursor.x - panelSize.width * 0.5, y: cursor.y - 16 - panelSize.height))

        XCTAssertEqual(
            AIPanelPositionCalculator.origin(placement: .bottomRight, panelSize: panelSize, selectionRect: nil, cursorPoint: cursor, visibleFrame: visible),
            NSPoint(x: 960, y: 20)
        )
        XCTAssertEqual(
            AIPanelPositionCalculator.origin(placement: .topRight, panelSize: panelSize, selectionRect: nil, cursorPoint: cursor, visibleFrame: visible),
            NSPoint(x: 960, y: 600)
        )
        XCTAssertEqual(
            AIPanelPositionCalculator.origin(placement: .center, panelSize: panelSize, selectionRect: nil, cursorPoint: cursor, visibleFrame: visible),
            NSPoint(x: 490, y: 310)
        )
    }

    // MARK: - SSE & AIClient

    func testSSEStreamParserChunksReasoningAndNonStreamingJSONFallback() {
        var parser = SSEStreamParser()
        let reasoningChunk = Data("data: {\"choices\":[{\"delta\":{\"reasoning_content\":\"step 1\"}}]}\n\n".utf8)
        let chunk1 = Data("data: {\"choices\":[{\"delta\":{\"content\":\"你好\"}}]}\n\nda".utf8)
        let chunk2 = Data("ta: {\"choices\":[{\"delta\":{\"content\":\"世界\"}}]}\r\ndata: [DONE]\n".utf8)

        XCTAssertEqual(parser.append(reasoningChunk), [.thinking])
        XCTAssertEqual(parser.append(chunk1), [.delta("你好")])
        XCTAssertEqual(parser.append(chunk2), [.delta("世界"), .done])
        XCTAssertEqual(parser.finish(), [])

        // Single-line JSON body with trailing newline and pretty-printed JSON both fall back cleanly.
        for body in [
            "{\"choices\":[{\"message\":{\"content\":\"full response\"}}]}\n",
            "{\n  \"choices\": [\n    {\"message\": {\"content\": \"pretty response\"}}\n  ]\n}\n",
        ] {
            var fallback = SSEStreamParser()
            XCTAssertEqual(fallback.append(Data(body.utf8)), [])
            let events = fallback.finish()
            XCTAssertEqual(events.count, 2)
            XCTAssertEqual(events.last, .done)
        }
    }

    func testAIClientStreamChatReasoningAndLocalEndpoint() throws {
        let client = makeMockClient()
        let aiConfig = AIConfig(baseURL: "https://mock.local/v1", model: "deepseek-reasoner", systemPrompt: "sys")

        let sse = """
        data: {"choices":[{"delta":{"reasoning_content":"Let me think..."}}]}

        data: {"choices":[{"delta":{"reasoning":"still thinking"}}]}

        data: {"choices":[{"delta":{"content":"Hel"}}]}

        data: {"choices":[{"delta":{"content":"lo!"}}]}

        data: [DONE]

        """
        MockAIURLProtocol.handler = { [weak self] req in
            guard let self else { throw URLError(.cancelled) }
            let response = try self.makeHTTPResponse(for: req, statusCode: 200, headers: ["Content-Type": "text/event-stream"])
            return (response, Data(sse.utf8))
        }

        var streamed = ""
        var thinkingCallbacks = 0
        let doneExp = expectation(description: "stream completes")
        client.streamChat(
            config: aiConfig,
            apiKey: "sk-test-123",
            prompt: "Translate:",
            inputText: "Bonjour",
            onThinking: { thinkingCallbacks += 1 },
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
        XCTAssertEqual(thinkingCallbacks, 1, "Reasoning tokens should notify thinking once without leaking into output")
        XCTAssertEqual(streamed, "Hello!")
        XCTAssertEqual(MockAIURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer sk-test-123")
        let body = try XCTUnwrap(MockAIURLProtocol.lastRequestBody)
        let decoded = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(decoded["model"] as? String, "deepseek-reasoner")
        XCTAssertEqual(decoded["stream"] as? Bool, true)

        // Local loopback endpoint succeeds without an API key and omits Authorization header.
        let ollamaConfig = AIConfig(baseURL: "http://localhost:11434/v1", model: "llama3.2", systemPrompt: "")
        let localExp = expectation(description: "local stream completes")
        client.streamChat(
            config: ollamaConfig,
            apiKey: "",
            prompt: "Hi",
            inputText: "Test",
            onDelta: { _ in },
            onComplete: { result in
                guard case .success("Hello!") = result else {
                    return XCTFail("Expected local Ollama success, got \(result)")
                }
                localExp.fulfill()
            }
        )
        wait(for: [localExp], timeout: 2.0)
        XCTAssertNil(MockAIURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"))
    }

    func testAIClientTestConnectionHTTPErrorAndValidation() {
        let client = makeMockClient()
        let aiConfig = AIConfig(baseURL: "https://mock.local/v1", model: "gpt-4o-mini", systemPrompt: "")

        MockAIURLProtocol.handler = { [weak self] req in
            guard let self else { throw URLError(.cancelled) }
            let response = try self.makeHTTPResponse(for: req, statusCode: 200)
            return (response, Data(#"{"choices":[{"message":{"content":"pong"}}]}"#.utf8))
        }
        let okExp = expectation(description: "testConnection succeeds")
        client.testConnection(config: aiConfig, apiKey: "sk-ok") { result in
            if case .failure(let err) = result { XCTFail("Unexpected error: \(err)") }
            okExp.fulfill()
        }
        wait(for: [okExp], timeout: 2.0)

        MockAIURLProtocol.handler = { [weak self] req in
            guard let self else { throw URLError(.cancelled) }
            let response = try self.makeHTTPResponse(for: req, statusCode: 401)
            return (response, Data(#"{"error":{"message":"Invalid key"}}"#.utf8))
        }
        let errExp = expectation(description: "http 401 error")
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

        // Pre-flight validation errors do not require network access.
        let missingKeyExp = expectation(description: "missing key")
        client.testConnection(config: aiConfig, apiKey: "  ") { result in
            guard case .failure(.missingAPIKey) = result else { return XCTFail("Expected missingAPIKey, got \(result)") }
            missingKeyExp.fulfill()
        }
        let missingModelExp = expectation(description: "missing model")
        client.testConnection(config: AIConfig(baseURL: "https://mock.local/v1", model: " ", systemPrompt: ""), apiKey: "sk-ok") { result in
            guard case .failure(.missingModel) = result else { return XCTFail("Expected missingModel, got \(result)") }
            missingModelExp.fulfill()
        }
        let badURLExp = expectation(description: "invalid url")
        client.testConnection(config: AIConfig(baseURL: "not-a-url", model: "m", systemPrompt: ""), apiKey: "sk-ok") { result in
            guard case .failure(.invalidBaseURL) = result else { return XCTFail("Expected invalidBaseURL, got \(result)") }
            badURLExp.fulfill()
        }
        wait(for: [missingKeyExp, missingModelExp, badURLExp], timeout: 2.0)
    }

    // MARK: - Guard & Profiles

    func testSensitiveAppGuardBoundaryCases() {
        XCTAssertEqual(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.apple.keychainaccess", localizedName: "Keychain Access"), "Keychain Access")
        XCTAssertEqual(SensitiveAppGuard.blockedAppName(bundleIdentifier: "COM.APPLE.PASSWORDS", localizedName: ""), "COM.APPLE.PASSWORDS")
        XCTAssertEqual(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.1password.1password.helper", localizedName: "1Password"), "1Password")
        XCTAssertEqual(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.bitwarden.desktop", localizedName: "Bitwarden"), "Bitwarden")
        XCTAssertNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: "com.microsoft.VSCode", localizedName: "VS Code"))
        XCTAssertNil(SensitiveAppGuard.blockedAppName(bundleIdentifier: nil, localizedName: "Unknown"))
    }

    func testAIProfileStoreMigrationIsolationAndDeletion() throws {
        let suiteName = "BarPilotAIProfileTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("https://legacy.example.com/v1", forKey: AIProfileStore.legacyBaseURLKey)
        defaults.set("legacy-model", forKey: AIProfileStore.legacyModelKey)
        defaults.set("  legacy prompt  ", forKey: AIProfileStore.legacySystemPromptKey)

        let keychain = StubKeychainStore()
        try keychain.saveAPIKey("sk-legacy", account: AIKeychainStore.defaultAccount)

        let store = AIProfileStore(defaults: defaults, keychain: keychain)
        let migrated = store.activeProfile
        XCTAssertEqual(migrated.id, AIProfile.defaultID)
        XCTAssertEqual(migrated.baseURL, "https://legacy.example.com/v1")
        XCTAssertEqual(migrated.model, "legacy-model")
        XCTAssertEqual(migrated.systemPrompt, "legacy prompt")
        XCTAssertEqual(migrated.keychainAccount, AIKeychainStore.defaultAccount)
        XCTAssertTrue(store.hasAPIKey(for: migrated))
        XCTAssertEqual(keychain.loadCount, 0, "hasAPIKey must not trigger secret load")

        // Adding duplicate templates suffixes names and isolates Keychain accounts.
        let deepSeek1 = store.addProfile(from: .deepSeek)
        let deepSeek2 = store.addProfile(from: .deepSeek)
        XCTAssertEqual(deepSeek2.name, "\(deepSeek1.name) 2")
        XCTAssertNotEqual(deepSeek1.keychainAccount, migrated.keychainAccount)
        try store.saveAPIKey("sk-ds1", for: deepSeek1)
        try store.saveAPIKey("sk-ds2", for: deepSeek2)

        // Deleting a non-active profile preserves the currently active profile.
        _ = store.selectProfile(id: deepSeek2.id)
        let stillActive = store.deleteProfile(id: deepSeek1.id)
        XCTAssertEqual(stillActive.id, deepSeek2.id)
        XCTAssertEqual(store.activeProfile.id, deepSeek2.id)
        XCTAssertNil(keychain.keys[deepSeek1.keychainAccount])
        XCTAssertEqual(keychain.keys[deepSeek2.keychainAccount], "sk-ds2")

        // Deleting the active profile falls back to the remaining profile; last profile cannot be deleted.
        let remaining = store.deleteProfile(id: deepSeek2.id)
        XCTAssertEqual(remaining.id, migrated.id)
        XCTAssertEqual(store.deleteProfile(id: migrated.id).id, migrated.id)
        XCTAssertEqual(store.loadProfiles().count, 1)
    }

    // MARK: - AIActionRunner

    func testAIActionRunnerSensitiveGuardMissingKeyAndEmptyInput() {
        // 1. Sensitive app blocks BEFORE either AX selection or clipboard is read, and clears active working state.
        let store = StatusBusStore(doneTTL: 4.0)
        let panel = SpyFloatingPanel()
        var isBlocked = false
        var selectedRead = false
        var clipboardRead = false
        var firstRequest: StubCancellable?

        let runner = makeRunner(
            store: store,
            panel: panel,
            blockedApp: { isBlocked ? "1Password" : nil },
            selection: {
                selectedRead = true
                return SelectedTextSnapshot(text: "initial", screenRect: nil)
            },
            clipboard: {
                clipboardRead = true
                return "secret"
            },
            streamChat: { _, _, _, _, _, _, _ in
                let token = StubCancellable()
                firstRequest = token
                return token
            }
        )
        runner.run(title: "First", prompt: "P:", iconName: nil)
        XCTAssertEqual(store.snapshot.state, .working)

        selectedRead = false
        clipboardRead = false
        isBlocked = true
        runner.run(title: "翻译", prompt: "Translate:", iconName: "globe")
        XCTAssertTrue(firstRequest?.cancelled == true)
        XCTAssertFalse(selectedRead, "Must NOT read AX selection when a sensitive app is active")
        XCTAssertFalse(clipboardRead, "Must NOT read clipboard when a sensitive app is active")
        XCTAssertEqual(panel.notices.count, 1)
        XCTAssertEqual(store.snapshot.state, .idle, "Blocked run must clear cancelled stream's working status")

        // 2. Missing remote API key aborts with error state and notice.
        let missingKeyStore = StatusBusStore(doneTTL: 4.0)
        let missingKeyPanel = SpyFloatingPanel()
        var calledWithoutKey = false
        let noKeyRunner = makeRunner(
            store: missingKeyStore,
            panel: missingKeyPanel,
            apiKey: { nil },
            streamChat: { _, _, _, _, _, _, _ in
                calledWithoutKey = true
                return StubCancellable()
            }
        )
        noKeyRunner.run(title: "总结", prompt: "Summarize:", iconName: nil)
        XCTAssertFalse(calledWithoutKey)
        XCTAssertEqual(missingKeyPanel.notices.count, 1)
        XCTAssertEqual(missingKeyStore.snapshot.state, .error)

        // 3. Empty selection + whitespace clipboard aborts cleanly without streaming.
        let emptyStore = StatusBusStore(doneTTL: 4.0)
        let emptyPanel = SpyFloatingPanel()
        var calledOnEmpty = false
        let emptyRunner = makeRunner(
            store: emptyStore,
            panel: emptyPanel,
            selection: { nil },
            clipboard: { "  \n " },
            streamChat: { _, _, _, _, _, _, _ in
                calledOnEmpty = true
                return StubCancellable()
            }
        )
        emptyRunner.run(title: "总结", prompt: "Summarize:", iconName: nil)
        XCTAssertFalse(calledOnEmpty)
        XCTAssertEqual(emptyPanel.notices.count, 1)
        XCTAssertEqual(emptyStore.snapshot.state, .idle)
    }

    func testAIActionRunnerSelectionPrecedenceStopRetryErrorAndFallback() {
        let store = StatusBusStore(doneTTL: 4.0)
        let panel = SpyFloatingPanel()
        let expectedRect = CGRect(x: 320, y: 540, width: 140, height: 22)
        var clipboardRead = false
        var capturedInputs: [String] = []
        var requests: [StubCancellable] = []
        var thinkingHandlers: [() -> Void] = []
        var deltaHandlers: [(String) -> Void] = []
        var completeHandlers: [(Result<String, AIClientError>) -> Void] = []

        let runner = makeRunner(
            store: store,
            panel: panel,
            selection: { SelectedTextSnapshot(text: "Selected AX text", screenRect: expectedRect) },
            clipboard: {
                clipboardRead = true
                return "Fallback clipboard"
            },
            streamChat: { _, _, _, inputText, onThinking, onDelta, onComplete in
                capturedInputs.append(inputText)
                thinkingHandlers.append(onThinking)
                deltaHandlers.append(onDelta)
                completeHandlers.append(onComplete)
                let token = StubCancellable()
                requests.append(token)
                return token
            }
        )

        runner.run(title: "润色", prompt: "Polish:", iconName: "wand.and.stars")
        XCTAssertFalse(clipboardRead, "Clipboard should not be read when AX selection is non-empty")
        XCTAssertEqual(capturedInputs, ["Selected AX text"])
        XCTAssertEqual(panel.lastAnchorRect, expectedRect)
        XCTAssertEqual(panel.lastReposition, true)
        XCTAssertEqual(store.snapshot.state, .working)

        thinkingHandlers[0]()
        XCTAssertEqual(panel.thinkingCount, 1)

        deltaHandlers[0]("Partial ")
        XCTAssertEqual(panel.deltas, ["Partial "])

        panel.lastOnStop?()
        XCTAssertTrue(requests[0].cancelled)
        XCTAssertEqual(store.snapshot.state, .idle)

        // Retry replays captured input & anchor without repositioning a visible panel.
        panel.lastAnchorRect = nil
        panel.lastOnRetry?()
        XCTAssertEqual(capturedInputs, ["Selected AX text", "Selected AX text"])
        XCTAssertEqual(panel.lastAnchorRect, expectedRect)
        XCTAssertEqual(panel.lastReposition, false)
        completeHandlers[1](.failure(.networkError("offline")))
        XCTAssertEqual(panel.failureMessage, "offline")
        XCTAssertEqual(store.snapshot.state, .error)

        // Clipboard fallback passes nil anchor rect when AX selection is whitespace.
        let fallbackPanel = SpyFloatingPanel()
        var fallbackInput: String?
        let fallbackRunner = makeRunner(
            store: StatusBusStore(doneTTL: 4.0),
            panel: fallbackPanel,
            selection: { SelectedTextSnapshot(text: "   ", screenRect: expectedRect) },
            clipboard: { "Clipboard fallback" },
            streamChat: { _, _, _, inputText, _, _, _ in
                fallbackInput = inputText
                return StubCancellable()
            }
        )
        fallbackRunner.run(title: "总结", prompt: "Summarize:", iconName: "text.alignleft")
        XCTAssertEqual(fallbackInput, "Clipboard fallback")
        XCTAssertNil(fallbackPanel.lastAnchorRect)
    }

    func testAIActionRunnerStaleCancellationDoesNotClobberNewerRequest() {
        let store = StatusBusStore(doneTTL: 4.0)
        let panel = SpyFloatingPanel()
        var completions: [(Result<String, AIClientError>) -> Void] = []
        var requests: [StubCancellable] = []

        let runner = makeRunner(store: store, panel: panel, streamChat: { _, _, _, _, _, _, onComplete in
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

        completions[0](.failure(.cancelled))
        XCTAssertEqual(store.snapshot.state, .working)
        XCTAssertNil(panel.failureMessage)

        completions[1](.success("Second done"))
        XCTAssertTrue(panel.didFinish)
        XCTAssertEqual(store.snapshot.state, .done)
    }

    // MARK: - Markdown & Floating Panel

    func testMarkdownRendererFormatsBlocksInlineAndEdgeCases() throws {
        let markdown = "## Summary\r\n#### Sub\r\nUse **BarPilot** with `swift build` and a*b + c**bold** plus **** and ``:\r\n- First item\r\n```swift\r\nlet x = 42\r\n```"
        let rendered = MarkdownAttributedRenderer.render(markdown)
        let plain = rendered.string as NSString

        let headingRange = plain.range(of: "Summary")
        XCTAssertNotEqual(headingRange.location, NSNotFound)
        let headingFont = try XCTUnwrap(rendered.attribute(.font, at: headingRange.location, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(headingFont.pointSize, 13.5, accuracy: 0.01)
        XCTAssertEqual(rendered.attribute(.foregroundColor, at: headingRange.location, effectiveRange: nil) as? NSColor, TerminalTheme.nsGreen)

        let h4Range = plain.range(of: "Sub")
        XCTAssertNotEqual(h4Range.location, NSNotFound)
        XCTAssertEqual(rendered.attribute(.foregroundColor, at: h4Range.location, effectiveRange: nil) as? NSColor, TerminalTheme.nsGreen)

        let boldRange = plain.range(of: "BarPilot")
        XCTAssertNotEqual(boldRange.location, NSNotFound)
        let boldFont = try XCTUnwrap(rendered.attribute(.font, at: boldRange.location, effectiveRange: nil) as? NSFont)
        XCTAssertTrue(NSFontManager.shared.traits(of: boldFont).contains(.boldFontMask))

        let inlineRange = plain.range(of: "swift build")
        XCTAssertNotEqual(inlineRange.location, NSNotFound)
        XCTAssertEqual(rendered.attribute(.foregroundColor, at: inlineRange.location, effectiveRange: nil) as? NSColor, TerminalTheme.nsCyan)
        XCTAssertEqual(rendered.attribute(.backgroundColor, at: inlineRange.location, effectiveRange: nil) as? NSColor, TerminalTheme.nsSurface)

        // Stray single `*` before `**bold**` must not swallow the bold delimiter; empty `****` / `` remain literal.
        XCTAssertTrue(rendered.string.contains("a*b + cbold"))
        XCTAssertTrue(rendered.string.contains("****"))
        XCTAssertTrue(rendered.string.contains("``"))
        XCTAssertTrue(rendered.string.contains("• First item"))

        let codeRange = plain.range(of: "let x = 42")
        XCTAssertNotEqual(codeRange.location, NSNotFound)
        let codeFont = try XCTUnwrap(rendered.attribute(.font, at: codeRange.location, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(codeFont.pointSize, 11.5, accuracy: 0.01)
        XCTAssertEqual(rendered.attribute(.backgroundColor, at: codeRange.location, effectiveRange: nil) as? NSColor, TerminalTheme.nsInputSurface)
        XCTAssertFalse(rendered.string.contains("```"))

        // Unclosed code fence while streaming still renders partial code lines.
        let unclosed = MarkdownAttributedRenderer.render("```python\nprint(1)")
        XCTAssertEqual(unclosed.string, "print(1)")
    }

    func testAIFloatingPanelStreamingThrottleStopCopyRetryAndCleanup() {
        let floating = AIFloatingPanel()
        floating.activatesOnPresent = false
        defer { floating.close() }

        XCTAssertEqual(floating.panel.level, .floating)
        XCTAssertTrue(floating.panel.styleMask.contains(.borderless))
        XCTAssertTrue(floating.panel.canBecomeKey)

        var stopCount = 0
        var retryCount = 0
        floating.beginStreaming(
            title: "解释代码",
            iconName: "chevron.left.forwardslash.chevron.right",
            anchorRect: nil,
            onStop: { stopCount += 1 },
            onRetry: { retryCount += 1 }
        )
        XCTAssertTrue(floating.isStreaming)
        XCTAssertTrue(floating.isStopButtonVisible)
        XCTAssertFalse(floating.isRetryButtonVisible)

        floating.markThinking()
        XCTAssertEqual(floating.mode, .thinking)

        floating.appendDelta("**Bold** and `code`")
        XCTAssertEqual(floating.mode, .streaming)
        XCTAssertEqual(floating.currentText, "**Bold** and `code`")
        XCTAssertEqual(floating.renderedAttributedText.string, "Bold and code")

        // Large payload (> 4096 chars) throttles during streaming and flushes cleanly on stop.
        let bigChunk = String(repeating: "x", count: 4500)
        floating.appendDelta(bigChunk)
        floating.handleStopClicked()
        XCTAssertEqual(stopCount, 1)
        XCTAssertEqual(floating.mode, .stopped)
        XCTAssertEqual(floating.renderedAttributedText.string, "Bold and code" + bigChunk)
        XCTAssertFalse(floating.isStopButtonVisible)
        XCTAssertTrue(floating.isRetryButtonVisible)

        let pasteboardName = NSPasteboard.Name("com.coldwave96.BarPilot.test.\(UUID().uuidString)")
        let pasteboard = NSPasteboard(name: pasteboardName)
        defer { pasteboard.releaseGlobally() }

        floating.copyCurrentText(to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "**Bold** and `code`" + bigChunk)

        floating.handleRetryClicked()
        XCTAssertEqual(retryCount, 1)

        // showNotice cancels an active stream once, and close() clears raw text.
        var noticeStopCount = 0
        floating.beginStreaming(title: "Stream", iconName: nil, anchorRect: nil, onStop: { noticeStopCount += 1 }, onRetry: {})
        floating.showNotice(title: "Notice", message: "Info", iconName: nil, autoDismissAfter: 0)
        XCTAssertEqual(noticeStopCount, 1)
        XCTAssertEqual(floating.mode, .notice)

        floating.close()
        XCTAssertEqual(floating.currentText, "")
        XCTAssertEqual(floating.renderedAttributedText.string, "")
    }
}
