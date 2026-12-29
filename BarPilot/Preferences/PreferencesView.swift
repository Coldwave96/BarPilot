//
//  PreferencesView.swift
//  BarPilot
//
//  SwiftUI preferences window covering BYOK AI config (Keychain-backed API key),
//  PilotPet & StatusBus testing, and layout file management.
//

import AppKit
import SwiftUI

final class PreferencesViewModel: ObservableObject {
    @Published var baseURL: String = ""
    @Published var model: String = ""
    @Published var systemPrompt: String = ""
    @Published var apiKey: String = ""
    @Published var hasSavedAPIKey = false

    @Published var isTestingConnection = false
    @Published var connectionFeedback: String?
    @Published var connectionSucceeded: Bool?
    @Published var aiSaveFeedback: String?
    @Published var aiSaveSucceeded: Bool?

    let socketPath: String = StatusBusServer.defaultSocketPath
    @Published var copiedCommandFeedback = false

    @Published var layoutFeedback: String?

    private var activeTestRequest: AICancellable?
    private var copiedResetWork: DispatchWorkItem?

    init() {
        reloadFromStorage()
    }

    func reloadFromStorage() {
        baseURL = AppSettings.aiBaseURL
        model = AppSettings.aiModel
        systemPrompt = AppSettings.aiSystemPrompt
        let storedKey = AIKeychainStore.shared.loadAPIKey()
        apiKey = storedKey ?? ""
        hasSavedAPIKey = storedKey != nil
    }

    @discardableResult
    func saveAIConfiguration() -> Bool {
        let trimmedBaseURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSystemPrompt = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        AppSettings.aiBaseURL = trimmedBaseURL.isEmpty ? AppSettings.defaultAIBaseURL : trimmedBaseURL
        AppSettings.aiModel = trimmedModel.isEmpty ? AppSettings.defaultAIModel : trimmedModel
        AppSettings.aiSystemPrompt = trimmedSystemPrompt
        baseURL = AppSettings.aiBaseURL
        model = AppSettings.aiModel
        systemPrompt = AppSettings.aiSystemPrompt

        do {
            try AIKeychainStore.shared.saveAPIKey(trimmedKey)
            hasSavedAPIKey = !trimmedKey.isEmpty
            apiKey = trimmedKey
            aiSaveSucceeded = true
            aiSaveFeedback = trimmedKey.isEmpty
                ? NSLocalizedString("API key removed from Keychain", bundle: L10n.bundle, comment: "Preferences feedback")
                : NSLocalizedString("API key saved to Keychain.", bundle: L10n.bundle, comment: "Preferences feedback")
            return true
        } catch {
            aiSaveSucceeded = false
            aiSaveFeedback = error.localizedDescription
            return false
        }
    }

    func testConnection() {
        activeTestRequest?.cancel()
        activeTestRequest = nil
        connectionFeedback = nil
        connectionSucceeded = nil

        guard saveAIConfiguration() else { return }

        let config = AIConfig.current
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        isTestingConnection = true

        activeTestRequest = AIClient.shared.testConnection(config: config, apiKey: key) { [weak self] result in
            guard let self else { return }
            self.isTestingConnection = false
            self.activeTestRequest = nil
            switch result {
            case .success:
                self.connectionSucceeded = true
                self.connectionFeedback = NSLocalizedString("Connection succeeded.", bundle: L10n.bundle, comment: "Preferences feedback")
            case .failure(.cancelled):
                break
            case let .failure(error):
                self.connectionSucceeded = false
                self.connectionFeedback = error.localizedDescription
            }
        }
    }

    func copyTestCommand() {
        let escapedPath = socketPath.replacingOccurrences(of: "'", with: "'\\''")
        let command = "python3 -c 'import socket;s=socket.socket(socket.AF_UNIX);s.connect(\"\(escapedPath)\");s.sendall(b\"{\\\"state\\\":\\\"working\\\",\\\"label\\\":\\\"Test\\\",\\\"ttl\\\":10}\\n\")'"
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(command, forType: .string)

        copiedCommandFeedback = true
        copiedResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.copiedCommandFeedback = false
        }
        copiedResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    func previewPetState(_ state: PilotState) {
        switch state {
        case .idle:
            StatusBusStore.shared.resetToIdle()
        case .working:
            StatusBusStore.shared.update(state: .working, label: "Preview", app: nil, ttl: 15)
        case .waiting:
            StatusBusStore.shared.update(state: .waiting, label: "Waiting", app: nil, ttl: 15)
        case .done:
            StatusBusStore.shared.update(state: .done, label: "Done", app: nil, ttl: StatusBusStore.defaultDoneTTL)
        case .error:
            StatusBusStore.shared.update(state: .error, label: "Error", app: nil, ttl: 15)
        }
    }

    func openConfigDirectory() {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: appSupportDirectory, withIntermediateDirectories: true, attributes: nil)
        if fm.fileExists(atPath: standardConfigPath) {
            NSWorkspace.shared.selectFile(standardConfigPath, inFileViewerRootedAtPath: appSupportDirectory)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: appSupportDirectory, isDirectory: true))
        }
    }

    func reloadConfiguration() {
        TouchBarController.shared.reloadStandardConfig()
        layoutFeedback = NSLocalizedString("Configuration reloaded.", bundle: L10n.bundle, comment: "Preferences feedback")
    }

    func resetToDefaultLayout() {
        let fm = FileManager.default
        guard let bundledPath = Bundle.main.path(forResource: "defaultPreset", ofType: "json") else {
            layoutFeedback = NSLocalizedString("Failed to reset layout.", bundle: L10n.bundle, comment: "Preferences feedback")
            return
        }

        do {
            try fm.createDirectory(atPath: appSupportDirectory, withIntermediateDirectories: true, attributes: nil)
            let backupPath = appSupportDirectory.appending("/items.backup.json")
            let defaultData = try Data(contentsOf: URL(fileURLWithPath: bundledPath))
            if fm.fileExists(atPath: standardConfigPath) {
                if fm.fileExists(atPath: backupPath) {
                    try fm.removeItem(atPath: backupPath)
                }
                try fm.copyItem(atPath: standardConfigPath, toPath: backupPath)
                let handle = try FileHandle(forUpdating: AppPaths.standardPresetURL)
                defer { try? handle.close() }
                let previousSize = (try handle.readToEnd() ?? Data()).count
                try PresetDocument.writeInPlace(defaultData, to: handle, previousSize: previousSize)
            } else {
                try defaultData.write(to: AppPaths.standardPresetURL)
            }
            TouchBarController.shared.reloadPreset(path: standardConfigPath)
            layoutFeedback = NSLocalizedString("Reset to default layout.", bundle: L10n.bundle, comment: "Preferences feedback")
        } catch {
            layoutFeedback = error.localizedDescription
        }
    }

    deinit {
        activeTestRequest?.cancel()
        copiedResetWork?.cancel()
    }
}

struct PreferencesView: View {
    @ObservedObject var viewModel: PreferencesViewModel
    @State private var showingResetAlert = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                aiSection
                statusBusSection
                layoutSection
            }
            .padding(20)
        }
        .frame(minWidth: 520, minHeight: 540)
        .alert("Reset layout to defaults?", isPresented: $showingResetAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) {
                viewModel.resetToDefaultLayout()
            }
        } message: {
            Text("Your current items.json will be backed up to items.backup.json before restoring the default BarPilot preset.")
        }
    }

    private var aiSection: some View {
        card(title: L10n.tr("AI Configuration"), icon: "sparkles") {
            VStack(alignment: .leading, spacing: 10) {
                labeledField(L10n.tr("Base URL")) {
                    TextField("", text: $viewModel.baseURL)
                        .textFieldStyle(.roundedBorder)
                }
                labeledField(L10n.tr("Model ID")) {
                    TextField("", text: $viewModel.model)
                        .textFieldStyle(.roundedBorder)
                }
                labeledField(L10n.tr("System Prompt")) {
                    TextField("", text: $viewModel.systemPrompt)
                        .textFieldStyle(.roundedBorder)
                }
                labeledField(L10n.tr("API Key")) {
                    SecureField("", text: $viewModel.apiKey)
                        .textFieldStyle(.roundedBorder)
                }

                HStack(spacing: 6) {
                    Text("Stored securely in macOS Keychain:")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Text(verbatim: AIKeychainStore.defaultService)
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                    Spacer()
                    if viewModel.hasSavedAPIKey {
                        Text("Configured in Keychain")
                            .font(.caption)
                            .foregroundColor(.green)
                    } else {
                        Text("Not configured")
                            .font(.caption)
                            .foregroundColor(.orange)
                    }
                }

                HStack(spacing: 10) {
                    Button("Save") {
                        viewModel.saveAIConfiguration()
                    }
                    .keyboardShortcut(.defaultAction)

                    Button(action: { viewModel.testConnection() }) {
                        if viewModel.isTestingConnection {
                            Text("Testing…")
                        } else {
                            Text("Test Connection")
                        }
                    }
                    .disabled(viewModel.isTestingConnection)

                    if viewModel.isTestingConnection {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Spacer()
                }

                if let aiSaveFeedback = viewModel.aiSaveFeedback {
                    Text(verbatim: aiSaveFeedback)
                        .font(.caption)
                        .foregroundColor(viewModel.aiSaveSucceeded == true ? .green : .red)
                }
                if let connectionFeedback = viewModel.connectionFeedback {
                    Text(verbatim: connectionFeedback)
                        .font(.caption)
                        .foregroundColor(viewModel.connectionSucceeded == true ? .green : .red)
                }
            }
        }
    }

    private var statusBusSection: some View {
        card(title: L10n.tr("Pilot Pet & Status Bus"), icon: "pawprint") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Socket Path")
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack(spacing: 8) {
                    Text(verbatim: viewModel.socketPath)
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(NSColor.textBackgroundColor))
                        .cornerRadius(6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(Color(NSColor.separatorColor), lineWidth: 0.75)
                        )
                    Button(action: { viewModel.copyTestCommand() }) {
                        if viewModel.copiedCommandFeedback {
                            Text("Copied")
                        } else {
                            Text("Copy Test Command")
                        }
                    }
                }

                Text("Live Preview")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(.top, 2)
                HStack(spacing: 8) {
                    ForEach(PilotState.allCases, id: \.self) { state in
                        Button(action: { viewModel.previewPetState(state) }) {
                            Text(verbatim: state.rawValue)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(tint(for: state))
                    }
                }
            }
        }
    }

    private var layoutSection: some View {
        card(title: L10n.tr("Layout Configuration"), icon: "rectangle.3.group") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Button("Open Config Folder") {
                        viewModel.openConfigDirectory()
                    }
                    Button("Reload Configuration") {
                        viewModel.reloadConfiguration()
                    }
                    Spacer()
                    Button("Reset to Default Layout", role: .destructive) {
                        showingResetAlert = true
                    }
                }
                if let layoutFeedback = viewModel.layoutFeedback {
                    Text(verbatim: layoutFeedback)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    private func card<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .foregroundColor(.accentColor)
                Text(verbatim: title)
                    .font(.headline)
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(NSColor.controlBackgroundColor))
        .cornerRadius(10)
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color(NSColor.separatorColor).opacity(0.6), lineWidth: 0.75)
        )
    }

    private func labeledField<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: label)
                .font(.caption)
                .foregroundColor(.secondary)
            field()
        }
    }

    private func tint(for state: PilotState) -> Color {
        switch state {
        case .idle: return .secondary
        case .working: return .cyan
        case .waiting: return .yellow
        case .done: return .green
        case .error: return .red
        }
    }
}
