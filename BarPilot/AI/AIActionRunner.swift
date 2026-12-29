//
//  AIActionRunner.swift
//  BarPilot
//
//  Coordinates sensitive-app checks, read-only AX selected text (and screen bounds)
//  with clipboard fallback, Keychain API key loading, StatusBus updates, streaming AI
//  calls (including thinking models), stop/retry controls, and floating panel rendering.
//

import AppKit
import Foundation

final class AIActionRunner {
    typealias StreamHandler = (
        _ config: AIConfig,
        _ apiKey: String,
        _ prompt: String,
        _ inputText: String,
        _ onThinking: @escaping () -> Void,
        _ onDelta: @escaping (String) -> Void,
        _ onComplete: @escaping (Result<String, AIClientError>) -> Void
    ) -> AICancellable

    static let statusBusSource = "ai-action"

    private let store: StatusBusStore
    private let panel: AIFloatingPanelControlling
    private let frontmostBlockedApp: () -> String?
    private let readSelection: () -> SelectedTextSnapshot?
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
        readSelection: @escaping () -> SelectedTextSnapshot? = { SelectedTextReader.readFrontmostSelection() },
        readClipboard: @escaping () -> String? = { NSPasteboard.general.string(forType: .string) },
        loadConfig: @escaping () -> AIConfig,
        loadAPIKey: @escaping () -> String? = { AIProfileStore.shared.loadAPIKey(for: AIProfileStore.shared.activeProfile) },
        streamChat: @escaping StreamHandler = { config, apiKey, prompt, inputText, onThinking, onDelta, onComplete in
            AIClient.shared.streamChat(
                config: config,
                apiKey: apiKey,
                prompt: prompt,
                inputText: inputText,
                onThinking: onThinking,
                onDelta: onDelta,
                onComplete: onComplete
            )
        }
    ) {
        self.store = store
        self.panel = panel
        self.frontmostBlockedApp = frontmostBlockedApp
        self.readSelection = readSelection
        self.readClipboard = readClipboard
        self.loadConfig = loadConfig
        self.loadAPIKey = loadAPIKey
        self.streamChat = streamChat
    }

    func run(title: String, prompt: String, iconName: String?) {
        // 1. Check sensitive app BEFORE reading either AX selection or clipboard.
        if let blocked = frontmostBlockedApp() {
            cancelActiveRequest(clearStatusBus: true)
            let format = NSLocalizedString("Blocked in %@", bundle: L10n.bundle, comment: "AI sensitive app guard")
            let noticeTitle = String(format: format, blocked)
            let message = NSLocalizedString("Sensitive app is active — text was not read.", bundle: L10n.bundle, comment: "AI sensitive app guard")
            panel.showNotice(title: noticeTitle, message: message, iconName: "lock.shield", autoDismissAfter: 3.0, anchorRect: nil)
            return
        }

        // 2. Read-only AX selected text first (carrying screen bounds if exposed), falling back to clipboard.
        guard let resolved = resolveInput() else {
            cancelActiveRequest(clearStatusBus: true)
            let message = NSLocalizedString("No selected text or clipboard content.", bundle: L10n.bundle, comment: "AI action notice")
            panel.showNotice(title: title, message: message, iconName: iconName ?? "doc.on.clipboard", autoDismissAfter: 2.5, anchorRect: nil)
            return
        }

        startStream(
            title: title,
            prompt: prompt,
            iconName: iconName,
            inputText: resolved.text,
            anchorRect: resolved.screenRect,
            reposition: true
        )
    }

    private func resolveInput() -> SelectedTextSnapshot? {
        if let snapshot = readSelection(),
           !snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return snapshot
        }
        if let clipboard = readClipboard(),
           !clipboard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return SelectedTextSnapshot(text: clipboard, screenRect: nil)
        }
        return nil
    }

    private func startStream(
        title: String,
        prompt: String,
        iconName: String?,
        inputText: String,
        anchorRect: CGRect?,
        reposition: Bool
    ) {
        let config = loadConfig()
        let rawKey = loadAPIKey()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // 3. Load API key exclusively from macOS Keychain (optional only for local loopback endpoints like Ollama).
        if rawKey.isEmpty && !config.isLocalEndpoint {
            cancelActiveRequest()
            store.update(state: .error, label: "No API Key", app: nil, ttl: 4, source: Self.statusBusSource)
            let message = NSLocalizedString("API key is not configured in Keychain.", bundle: L10n.bundle, comment: "AI action notice")
            panel.showNotice(title: title, message: message, iconName: "key.slash", autoDismissAfter: 3.5, anchorRect: anchorRect)
            return
        }

        cancelActiveRequest()
        activeRequestID &+= 1
        let requestID = activeRequestID

        store.update(state: .working, label: title, app: nil, ttl: 120, source: Self.statusBusSource)
        panel.beginStreaming(
            title: title,
            iconName: iconName,
            anchorRect: anchorRect,
            reposition: reposition,
            onStop: { [weak self] in
                guard let self, self.activeRequestID == requestID else { return }
                self.cancelActiveRequest(clearStatusBus: true)
            },
            onRetry: { [weak self] in
                self?.startStream(
                    title: title,
                    prompt: prompt,
                    iconName: iconName,
                    inputText: inputText,
                    anchorRect: anchorRect,
                    reposition: false
                )
            }
        )

        var completedSynchronously = false
        let token = streamChat(
            config,
            rawKey,
            prompt,
            inputText,
            { [weak self] in
                guard let self, self.activeRequestID == requestID else { return }
                self.panel.markThinking()
            },
            { [weak self] delta in
                guard let self, self.activeRequestID == requestID else { return }
                self.panel.appendDelta(delta)
            },
            { [weak self] result in
                completedSynchronously = true
                guard let self, self.activeRequestID == requestID else { return }
                self.activeRequest = nil
                switch result {
                case .success:
                    self.panel.finishStreaming()
                    self.store.update(state: .done, label: title, app: nil, ttl: StatusBusStore.defaultDoneTTL, source: Self.statusBusSource)
                case .failure(.cancelled):
                    self.store.clearSource(Self.statusBusSource)
                case let .failure(error):
                    self.panel.failStreaming(message: error.localizedDescription)
                    self.store.update(state: .error, label: "AI Error", app: nil, ttl: 5, source: Self.statusBusSource)
                }
            }
        )
        if !completedSynchronously && activeRequestID == requestID {
            activeRequest = token
        }
    }

    func cancelActiveRequest(clearStatusBus: Bool = false) {
        let hadActive = activeRequest != nil
        activeRequestID &+= 1
        let request = activeRequest
        activeRequest = nil
        request?.cancel()
        if clearStatusBus && hadActive {
            store.clearSource(Self.statusBusSource)
        }
    }
}
