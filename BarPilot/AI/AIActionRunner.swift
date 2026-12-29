//
//  AIActionRunner.swift
//  BarPilot
//
//  Coordinates sensitive-app checks, clipboard reading, Keychain API key loading,
//  StatusBus updates, streaming AI calls, and floating panel rendering.
//

import AppKit
import Foundation

final class AIActionRunner {
    typealias StreamHandler = (
        _ config: AIConfig,
        _ apiKey: String,
        _ prompt: String,
        _ inputText: String,
        _ onDelta: @escaping (String) -> Void,
        _ onComplete: @escaping (Result<String, AIClientError>) -> Void
    ) -> AICancellable

    private let store: StatusBusStore
    private let panel: AIFloatingPanelControlling
    private let frontmostBlockedApp: () -> String?
    private let readClipboard: () -> String?
    private let loadConfig: () -> AIConfig
    private let loadAPIKey: () -> String?
    private let streamChat: StreamHandler

    private var activeRequest: AICancellable?
    private var activeRequestID: UInt64 = 0

    init(
        store: StatusBusStore = .shared,
        panel: AIFloatingPanelControlling = AIFloatingPanel.shared,
        frontmostBlockedApp: @escaping () -> String? = { SensitiveAppGuard.frontmostBlockedApp() },
        readClipboard: @escaping () -> String? = { NSPasteboard.general.string(forType: .string) },
        loadConfig: @escaping () -> AIConfig,
        loadAPIKey: @escaping () -> String? = { AIKeychainStore.shared.loadAPIKey() },
        streamChat: @escaping StreamHandler = { config, apiKey, prompt, inputText, onDelta, onComplete in
            AIClient.shared.streamChat(
                config: config,
                apiKey: apiKey,
                prompt: prompt,
                inputText: inputText,
                onDelta: onDelta,
                onComplete: onComplete
            )
        }
    ) {
        self.store = store
        self.panel = panel
        self.frontmostBlockedApp = frontmostBlockedApp
        self.readClipboard = readClipboard
        self.loadConfig = loadConfig
        self.loadAPIKey = loadAPIKey
        self.streamChat = streamChat
    }

    func run(title: String, prompt: String, iconName: String?) {
        // 1. Check sensitive app BEFORE reading the clipboard.
        if let blocked = frontmostBlockedApp() {
            cancelActiveRequest()
            let format = NSLocalizedString("Blocked in %@", bundle: L10n.bundle, comment: "AI sensitive app guard")
            let noticeTitle = String(format: format, blocked)
            let message = NSLocalizedString("Sensitive app is active — clipboard was not read.", bundle: L10n.bundle, comment: "AI sensitive app guard")
            panel.showNotice(title: noticeTitle, message: message, iconName: "lock.shield", autoDismissAfter: 3.0)
            return
        }

        // 2. Read plain text from clipboard.
        guard let rawText = readClipboard(),
              !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            cancelActiveRequest()
            let message = NSLocalizedString("Clipboard is empty.", bundle: L10n.bundle, comment: "AI action notice")
            panel.showNotice(title: title, message: message, iconName: iconName ?? "doc.on.clipboard", autoDismissAfter: 2.5)
            return
        }

        // 3. Load API key exclusively from macOS Keychain.
        guard let apiKey = loadAPIKey(),
              !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            cancelActiveRequest()
            store.update(state: .error, label: "No API Key", app: nil, ttl: 4)
            let message = NSLocalizedString("API key is not configured in Keychain.", bundle: L10n.bundle, comment: "AI action notice")
            panel.showNotice(title: title, message: message, iconName: "key.slash", autoDismissAfter: 3.5)
            return
        }

        cancelActiveRequest()
        activeRequestID &+= 1
        let requestID = activeRequestID

        let config = loadConfig()
        store.update(state: .working, label: title, app: nil, ttl: 120)
        panel.beginStreaming(title: title, iconName: iconName) { [weak self] in
            self?.cancelActiveRequest()
        }

        activeRequest = streamChat(
            config,
            apiKey,
            prompt,
            rawText,
            { [weak self] delta in
                guard let self, self.activeRequestID == requestID else { return }
                self.panel.appendDelta(delta)
            },
            { [weak self] result in
                guard let self, self.activeRequestID == requestID else { return }
                self.activeRequest = nil
                switch result {
                case .success:
                    self.panel.finishStreaming()
                    self.store.update(state: .done, label: title, app: nil, ttl: StatusBusStore.defaultDoneTTL)
                case .failure(.cancelled):
                    self.store.resetToIdle()
                case let .failure(error):
                    self.panel.failStreaming(message: error.localizedDescription)
                    self.store.update(state: .error, label: "AI Error", app: nil, ttl: 5)
                }
            }
        )
    }

    func cancelActiveRequest() {
        activeRequestID &+= 1
        let request = activeRequest
        activeRequest = nil
        request?.cancel()
    }
}
