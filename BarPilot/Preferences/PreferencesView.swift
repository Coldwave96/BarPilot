//
//  PreferencesView.swift
//  BarPilot
//
//  Two-column Terminal/CLI-styled preferences window:
//  - Left sidebar: category navigation ($ ai, $ pets, $ hooks, $ widgets, $ layout)
//  - Right detail pane: multi-profile AI + panel placement, scalable pet grid,
//    plain-language StatusBus/hook guides, Open-Meteo weather settings, and layout tools.
//

import AppKit
import SwiftUI

enum PreferencesCategory: String, CaseIterable, Identifiable {
    case ai
    case pets
    case integrations
    case widgets
    case layout

    var id: String { rawValue }

    var cliSlug: String {
        switch self {
        case .ai: return "ai"
        case .pets: return "pets"
        case .integrations: return "hooks"
        case .widgets: return "widgets"
        case .layout: return "layout"
        }
    }

    var localizedTitle: String {
        switch self {
        case .ai: return L10n.tr("AI Configuration")
        case .pets: return L10n.tr("Electronic Pets")
        case .integrations: return L10n.tr("Status Bus & Hooks")
        case .widgets: return L10n.tr("Widgets")
        case .layout: return L10n.tr("Layout & Preset")
        }
    }
}

enum AIAgentHookTarget: String, CaseIterable, Identifiable {
    case claudeCode
    case codex
    case antigravity

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    var configPath: String {
        switch self {
        case .claudeCode: return "~/.claude/settings.json"
        case .codex: return "~/.codex/hooks.json"
        case .antigravity: return "~/.gemini/config/hooks.json"
        }
    }

    var localizedHint: String {
        switch self {
        case .claudeCode:
            return L10n.tr("Merge into ~/.claude/settings.json — syncs working, waiting (!), and done.")
        case .codex:
            return L10n.tr("Merge into ~/.codex/hooks.json (syncs working and done). Also compatible with notify in ~/.codex/config.toml.")
        case .antigravity:
            return L10n.tr("Merge into ~/.gemini/config/hooks.json (global) or .agents/hooks.json (workspace) — syncs working, done, and tool errors.")
        }
    }
}

enum HookIntegrations {
    static let zshHookSnippet = #"source "$HOME/Library/Application Support/BarPilot/hooks/barpilot-zsh.zsh""#

    static func agentHookSnippet(for target: AIAgentHookTarget) -> String {
        let base = #"\"$HOME/Library/Application Support/BarPilot/hooks/agent-hook.sh\""#
        switch target {
        case .claudeCode:
            let cmd = "\(base) --source claude-code"
            return """
            {
              "hooks": {
                "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "\(cmd)" }] }],
                "PreToolUse": [{ "hooks": [{ "type": "command", "command": "\(cmd)" }] }],
                "Notification": [{ "hooks": [{ "type": "command", "command": "\(cmd)" }] }],
                "Stop": [{ "hooks": [{ "type": "command", "command": "\(cmd)" }] }]
              }
            }
            """
        case .codex:
            let cmd = "\(base) --source codex"
            return """
            {
              "hooks": {
                "UserPromptSubmit": [{ "hooks": [{ "type": "command", "command": "\(cmd)" }] }],
                "PreToolUse": [{ "matcher": ".*", "hooks": [{ "type": "command", "command": "\(cmd)" }] }],
                "Stop": [{ "hooks": [{ "type": "command", "command": "\(cmd)" }] }]
              }
            }
            """
        case .antigravity:
            let cmd = "\(base) --source antigravity"
            return """
            {
              "barpilot-status": {
                "PreInvocation": [
                  { "type": "command", "command": "\(cmd)", "timeout": 5 }
                ],
                "PreToolUse": [
                  { "matcher": "*", "hooks": [{ "type": "command", "command": "\(cmd)", "timeout": 5 }] }
                ],
                "PostToolUse": [
                  { "matcher": "*", "hooks": [{ "type": "command", "command": "\(cmd)", "timeout": 5 }] }
                ],
                "Stop": [
                  { "type": "command", "command": "\(cmd)", "timeout": 5 }
                ]
              }
            }
            """
        }
    }

    static func socketTestCommand(socketPath: String = StatusBusServer.defaultSocketPath) -> String {
        let escapedPath = socketPath.replacingOccurrences(of: "'", with: "'\\''")
        return "python3 -c 'import socket,sys;s=socket.socket(socket.AF_UNIX);s.connect(sys.argv[1]);s.sendall(b\"{\\\"state\\\":\\\"working\\\",\\\"label\\\":\\\"Test\\\",\\\"ttl\\\":10,\\\"source\\\":\\\"cli-test\\\"}\\n\")' '\(escapedPath)'"
    }

    @discardableResult
    static func syncBundledHook(named name: String, ext: String, executable: Bool) -> URL? {
        let fm = FileManager.default
        let destinationDir = AppPaths.hooksDirectoryURL
        let destination = destinationDir.appendingPathComponent("\(name).\(ext)")
        do {
            try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true, attributes: nil)
            guard let bundled = Bundle.main.url(forResource: name, withExtension: ext) else {
                NSLog("BarPilot Hooks: bundled hook resource \(name).\(ext) missing from app bundle")
                return nil
            }
            let data = try Data(contentsOf: bundled)
            try data.write(to: destination, options: .atomic)
            if executable {
                try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destination.path)
            }
            return destination
        } catch {
            NSLog("BarPilot Hooks: failed to install hook \(name).\(ext): \(error)")
            return nil
        }
    }

    @discardableResult
    static func copyZshHook() -> Bool {
        let synced = syncBundledHook(named: "barpilot-zsh", ext: "zsh", executable: false) != nil
        copyToPasteboard(zshHookSnippet)
        return synced
    }

    @discardableResult
    static func copyAgentHook(for target: AIAgentHookTarget) -> Bool {
        let synced = syncBundledHook(named: "agent-hook", ext: "sh", executable: true) != nil
        copyToPasteboard(agentHookSnippet(for: target))
        return synced
    }

    @discardableResult
    static func copySocketTestCommand(socketPath: String = StatusBusServer.defaultSocketPath) -> String {
        let command = socketTestCommand(socketPath: socketPath)
        copyToPasteboard(command)
        return command
    }

    private static func copyToPasteboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

final class PreferencesViewModel: ObservableObject {
    enum CopiedSnippet: Equatable {
        case testCommand
        case zshHook
        case agentHook
    }

    @Published var selectedCategory: PreferencesCategory = .ai

    // AI profile state
    @Published var profiles: [AIProfile] = []
    @Published var selectedProfileID: String = AIProfile.defaultID
    @Published var profileName: String = ""
    @Published var baseURL: String = ""
    @Published var model: String = ""
    @Published var systemPrompt: String = ""
    @Published var apiKey: String = ""
    @Published var hasSavedAPIKey = false
    @Published var panelPlacement: AIPanelPlacement = AIPanelPreferences.placement

    @Published var isTestingConnection = false
    @Published var connectionFeedback: String?
    @Published var connectionSucceeded: Bool?
    @Published var aiSaveFeedback: String?
    @Published var aiSaveSucceeded: Bool?

    // Pet & StatusBus state
    let socketPath: String = StatusBusServer.defaultSocketPath
    @Published var selectedSpecies: PetSpecies = PetPreferences.species
    @Published var selectedAgentHook: AIAgentHookTarget = .claudeCode
    @Published var copiedSnippet: CopiedSnippet?
    @Published var integrationFeedback: String?
    @Published var integrationFeedbackTarget: CopiedSnippet?
    @Published var integrationSucceeded: Bool?

    // Weather widget state
    @Published var weatherCityQuery: String = WeatherPreferences.savedLocation?.name ?? ""
    @Published var weatherSavedCity: String = WeatherPreferences.savedLocation?.name ?? ""
    @Published var weatherUnit: WeatherUnit = WeatherPreferences.unit
    @Published var isLookingUpWeather = false
    @Published var weatherFeedback: String?
    @Published var weatherSucceeded: Bool?

    // Layout state
    @Published var layoutFeedback: String?
    @Published var layoutSucceeded: Bool?

    private let profileStore: AIProfileStore
    private var activeTestRequest: AICancellable?
    private var activeWeatherTask: URLSessionDataTask?
    private var weatherRequestID: UInt64 = 0
    private var copiedResetWork: DispatchWorkItem?

    var isLocalEndpoint: Bool {
        AIConfig(baseURL: baseURL, model: model, systemPrompt: systemPrompt).isLocalEndpoint
    }

    var canDeleteCurrentProfile: Bool {
        profiles.count > 1
    }

    var appVersionLabel: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "2"
        return "v\(short) (\(build))"
    }

    init(profileStore: AIProfileStore = .shared) {
        self.profileStore = profileStore
        reloadFromStorage()
    }

    func reloadFromStorage() {
        cancelPendingRequests()
        profiles = profileStore.loadProfiles()
        applyLoadedProfile(profileStore.activeProfile)
        panelPlacement = AIPanelPreferences.placement
        selectedSpecies = PetPreferences.species
        let savedCity = WeatherPreferences.savedLocation?.name ?? ""
        weatherCityQuery = savedCity
        weatherSavedCity = savedCity
        weatherUnit = WeatherPreferences.unit
        clearFeedback()
    }

    func clearFeedback() {
        aiSaveFeedback = nil
        aiSaveSucceeded = nil
        connectionFeedback = nil
        connectionSucceeded = nil
        integrationFeedback = nil
        integrationFeedbackTarget = nil
        integrationSucceeded = nil
        weatherFeedback = nil
        weatherSucceeded = nil
        layoutFeedback = nil
        layoutSucceeded = nil
    }

    func cancelPendingRequests() {
        activeTestRequest?.cancel()
        activeTestRequest = nil
        isTestingConnection = false

        weatherRequestID &+= 1
        activeWeatherTask?.cancel()
        activeWeatherTask = nil
        isLookingUpWeather = false
    }

    // MARK: AI Profiles & Placement

    func selectProfile(id: String) {
        guard id != selectedProfileID else { return }
        cancelConnectionTest()
        let selected = profileStore.selectProfile(id: id)
        profiles = profileStore.loadProfiles()
        applyLoadedProfile(selected)
        resetAIFeedback()
    }

    func addProfile(template: AIProfileTemplate) {
        cancelConnectionTest()
        let created = profileStore.addProfile(from: template)
        profiles = profileStore.loadProfiles()
        applyLoadedProfile(created)
        resetAIFeedback()
    }

    func deleteCurrentProfile() {
        guard canDeleteCurrentProfile else { return }
        cancelConnectionTest()
        let next = profileStore.deleteProfile(id: selectedProfileID)
        profiles = profileStore.loadProfiles()
        applyLoadedProfile(next)
        resetAIFeedback()
    }

    private func cancelConnectionTest() {
        activeTestRequest?.cancel()
        activeTestRequest = nil
        isTestingConnection = false
    }

    private func resetAIFeedback() {
        aiSaveFeedback = nil
        aiSaveSucceeded = nil
        connectionFeedback = nil
        connectionSucceeded = nil
    }

    private func applyLoadedProfile(_ profile: AIProfile) {
        selectedProfileID = profile.id
        profileName = profile.name
        baseURL = profile.baseURL
        model = profile.model
        systemPrompt = profile.systemPrompt
        // Metadata-only check avoids macOS Keychain password prompts when opening Preferences.
        apiKey = ""
        hasSavedAPIKey = profileStore.hasAPIKey(for: profile)
    }

    func setPanelPlacement(_ placement: AIPanelPlacement) {
        panelPlacement = placement
        AIPanelPreferences.placement = placement
    }

    @discardableResult
    func saveAIConfiguration() -> Bool {
        let updated = profileStore.upsert(
            AIProfile(
                id: selectedProfileID,
                name: profileName,
                baseURL: baseURL,
                model: model,
                systemPrompt: systemPrompt
            )
        )
        profiles = profileStore.loadProfiles()
        profileName = updated.name
        baseURL = updated.baseURL
        model = updated.model
        systemPrompt = updated.systemPrompt

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else {
            hasSavedAPIKey = profileStore.hasAPIKey(for: updated)
            aiSaveSucceeded = true
            aiSaveFeedback = NSLocalizedString("AI profile saved.", bundle: L10n.bundle, comment: "Preferences feedback")
            return true
        }

        do {
            try profileStore.saveAPIKey(trimmedKey, for: updated)
            hasSavedAPIKey = true
            apiKey = ""
            aiSaveSucceeded = true
            aiSaveFeedback = NSLocalizedString("API key saved to Keychain.", bundle: L10n.bundle, comment: "Preferences feedback")
            return true
        } catch {
            aiSaveSucceeded = false
            aiSaveFeedback = error.localizedDescription
            return false
        }
    }

    private func targetProfile() -> AIProfile {
        profiles.first(where: { $0.id == selectedProfileID }) ?? profileStore.activeProfile
    }

    func clearSavedAPIKey() {
        let profile = targetProfile()
        do {
            try profileStore.deleteAPIKey(for: profile)
            apiKey = ""
            hasSavedAPIKey = false
            aiSaveSucceeded = true
            aiSaveFeedback = NSLocalizedString("API key removed from Keychain.", bundle: L10n.bundle, comment: "Preferences feedback")
        } catch {
            aiSaveSucceeded = false
            aiSaveFeedback = error.localizedDescription
        }
    }

    func testConnection() {
        cancelConnectionTest()
        connectionFeedback = nil
        connectionSucceeded = nil

        guard saveAIConfiguration() else { return }

        let target = targetProfile()
        let config = target.aiConfig
        let key = profileStore.loadAPIKey(for: target) ?? ""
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

    // MARK: Pets & StatusBus Hooks

    func selectSpecies(_ species: PetSpecies) {
        selectedSpecies = species
        PetPreferences.species = species
    }

    var zshHookSnippet: String {
        HookIntegrations.zshHookSnippet
    }

    func agentHookSnippet(for target: AIAgentHookTarget) -> String {
        HookIntegrations.agentHookSnippet(for: target)
    }

    func copyTestCommand() {
        HookIntegrations.copySocketTestCommand(socketPath: socketPath)
        markCopied(.testCommand, feedback: nil, succeeded: nil)
    }

    func copyZshHookCommand() {
        let synced = HookIntegrations.copyZshHook()
        let message = synced
            ? NSLocalizedString("Hook synced to Application Support/BarPilot/hooks and snippet copied.", bundle: L10n.bundle, comment: "Preferences feedback")
            : NSLocalizedString("Snippet copied, but failed to sync hook script.", bundle: L10n.bundle, comment: "Preferences feedback")
        markCopied(.zshHook, feedback: message, succeeded: synced)
    }

    func copyAgentHookConfig() {
        let synced = HookIntegrations.copyAgentHook(for: selectedAgentHook)
        let message = synced
            ? NSLocalizedString("Hook synced to Application Support/BarPilot/hooks and snippet copied.", bundle: L10n.bundle, comment: "Preferences feedback")
            : NSLocalizedString("Snippet copied, but failed to sync hook script.", bundle: L10n.bundle, comment: "Preferences feedback")
        markCopied(.agentHook, feedback: message, succeeded: synced)
    }

    private func markCopied(_ kind: CopiedSnippet, feedback: String?, succeeded: Bool?) {
        copiedSnippet = kind
        integrationFeedback = feedback
        integrationFeedbackTarget = feedback == nil ? nil : kind
        integrationSucceeded = succeeded
        copiedResetWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.copiedSnippet = nil
        }
        copiedResetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }

    private static let previewStatusSource = "preview"

    func previewPetState(_ state: PilotState) {
        switch state {
        case .idle:
            StatusBusStore.shared.clearSource(Self.previewStatusSource)
        case .working:
            StatusBusStore.shared.update(state: .working, label: "Preview", app: nil, ttl: 15, source: Self.previewStatusSource)
        case .waiting:
            StatusBusStore.shared.update(state: .waiting, label: "Waiting", app: nil, ttl: 15, source: Self.previewStatusSource)
        case .done:
            StatusBusStore.shared.update(state: .done, label: "Done", app: nil, ttl: StatusBusStore.defaultDoneTTL, source: Self.previewStatusSource)
        case .error:
            StatusBusStore.shared.update(state: .error, label: "Error", app: nil, ttl: 15, source: Self.previewStatusSource)
        }
    }

    // MARK: Weather Widget Settings

    func saveWeatherCity() {
        let query = weatherCityQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            useAutomaticWeatherLocation()
            return
        }

        activeWeatherTask?.cancel()
        weatherRequestID &+= 1
        let expectedID = weatherRequestID

        isLookingUpWeather = true
        weatherFeedback = nil
        weatherSucceeded = nil
        activeWeatherTask = WeatherGeocodingClient.search(city: query) { [weak self] result in
            guard let self, self.weatherRequestID == expectedID else { return }
            self.activeWeatherTask = nil
            self.isLookingUpWeather = false
            switch result {
            case let .success(location):
                WeatherPreferences.saveLocation(location)
                self.weatherCityQuery = location.name
                self.weatherSavedCity = location.name
                self.weatherSucceeded = true
                let format = NSLocalizedString("Weather city saved: %@", bundle: L10n.bundle, comment: "Weather feedback")
                self.weatherFeedback = String(format: format, "\(location.name) (\(String(format: "%.2f, %.2f", location.latitude, location.longitude)))")
            case let .failure(error):
                self.weatherSucceeded = false
                self.weatherFeedback = error.localizedDescription
            }
        }
    }

    func useAutomaticWeatherLocation() {
        weatherRequestID &+= 1
        activeWeatherTask?.cancel()
        activeWeatherTask = nil
        isLookingUpWeather = false

        WeatherPreferences.saveLocation(nil)
        weatherCityQuery = ""
        weatherSavedCity = ""
        weatherSucceeded = true
        weatherFeedback = NSLocalizedString("Switched to automatic IP location.", bundle: L10n.bundle, comment: "Weather feedback")
    }

    func setWeatherUnit(_ unit: WeatherUnit) {
        weatherUnit = unit
        WeatherPreferences.unit = unit
    }

    // MARK: Layout & Preset

    func openConfigDirectory() {
        let fm = FileManager.default
        try? fm.createDirectory(atPath: appSupportDirectory, withIntermediateDirectories: true, attributes: nil)
        if fm.fileExists(atPath: standardConfigPath) {
            NSWorkspace.shared.selectFile(standardConfigPath, inFileViewerRootedAtPath: appSupportDirectory)
        } else {
            NSWorkspace.shared.open(URL(fileURLWithPath: appSupportDirectory, isDirectory: true))
        }
    }

    func openCustomizer() {
        CustomizerWindowController.shared.show()
    }

    func reloadConfiguration() {
        TouchBarController.shared.reloadStandardConfig()
        layoutSucceeded = true
        layoutFeedback = NSLocalizedString("Configuration reloaded.", bundle: L10n.bundle, comment: "Preferences feedback")
    }

    func resetToDefaultLayout() {
        let fm = FileManager.default
        guard let bundledPath = Bundle.main.path(forResource: "defaultPreset", ofType: "json") else {
            layoutSucceeded = false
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
            TouchBarController.shared.scheduleReload(path: standardConfigPath)
            layoutSucceeded = true
            layoutFeedback = NSLocalizedString("Reset to default layout.", bundle: L10n.bundle, comment: "Preferences feedback")
        } catch {
            layoutSucceeded = false
            layoutFeedback = error.localizedDescription
        }
    }

    deinit {
        activeTestRequest?.cancel()
        activeWeatherTask?.cancel()
        copiedResetWork?.cancel()
    }
}

struct PreferencesView: View {
    @ObservedObject var viewModel: PreferencesViewModel
    @State private var showingResetAlert = false

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(TerminalTheme.border)
                .frame(height: 1)

            HStack(spacing: 0) {
                sidebar
                Rectangle()
                    .fill(TerminalTheme.border)
                    .frame(width: 1)
                detailPane
            }
        }
        .background(TerminalTheme.canvas)
        .preferredColorScheme(.dark)
        .tint(TerminalTheme.green)
        .frame(minWidth: 720, minHeight: 520)
        .alert("Reset layout to defaults?", isPresented: $showingResetAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Reset", role: .destructive) {
                viewModel.resetToDefaultLayout()
            }
        } message: {
            Text("Your current items.json will be backed up to items.backup.json before restoring the default BarPilot preset.")
        }
    }

    // MARK: Left Category Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Categories")
                .font(TerminalTheme.font(size: 10.5, weight: .semibold))
                .foregroundColor(TerminalTheme.textMuted)
                .padding(.horizontal, 10)
                .padding(.top, 12)
                .padding(.bottom, 4)

            ForEach(PreferencesCategory.allCases) { category in
                let isSelected = viewModel.selectedCategory == category
                Button {
                    viewModel.selectedCategory = category
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: isSelected ? ">" : " ")
                            .font(TerminalTheme.font(size: 12, weight: .bold))
                            .foregroundColor(TerminalTheme.green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: "$ \(category.cliSlug)")
                                .font(TerminalTheme.font(size: 12, weight: isSelected ? .semibold : .regular))
                                .foregroundColor(isSelected ? TerminalTheme.green : TerminalTheme.textPrimary)
                            Text(verbatim: category.localizedTitle)
                                .font(TerminalTheme.font(size: 10))
                                .foregroundColor(isSelected ? TerminalTheme.textPrimary.opacity(0.85) : TerminalTheme.textSecondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isSelected ? TerminalTheme.surface : Color.clear)
                    .cornerRadius(4)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(isSelected ? TerminalTheme.green.opacity(0.75) : Color.clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "barpilot@macos")
                    .font(TerminalTheme.font(size: 10, weight: .semibold))
                    .foregroundColor(TerminalTheme.green)
                Text(verbatim: viewModel.appVersionLabel)
                    .font(TerminalTheme.font(size: 10))
                    .foregroundColor(TerminalTheme.textMuted)
            }
            .padding(12)
        }
        .padding(.horizontal, 8)
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(TerminalTheme.inputSurface)
    }

    // MARK: Right Detail Pane

    private var detailPane: some View {
        ZStack {
            TerminalTheme.canvas
            TerminalScanlineOverlay()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch viewModel.selectedCategory {
                    case .ai:
                        aiDetail
                    case .pets:
                        petsDetail
                    case .integrations:
                        integrationsDetail
                    case .widgets:
                        widgetsDetail
                    case .layout:
                        layoutDetail
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: 1. AI Configuration & Floating Panel Placement

    private var aiDetail: some View {
        let placementColumns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8),
        ]

        return VStack(alignment: .leading, spacing: 14) {
            // Card 1: Profile Selector Bar
            TerminalPanel(title: L10n.tr("AI Profiles"), subtitle: viewModel.model) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(viewModel.profiles) { profile in
                                    let isSelected = profile.id == viewModel.selectedProfileID
                                    Button(action: { viewModel.selectProfile(id: profile.id) }) {
                                        HStack(spacing: 6) {
                                            Circle()
                                                .fill(isSelected ? TerminalTheme.green : TerminalTheme.textMuted)
                                                .frame(width: 6, height: 6)
                                            Text(verbatim: profile.name)
                                                .font(TerminalTheme.font(size: 11.5, weight: isSelected ? .semibold : .regular))
                                                .foregroundColor(isSelected ? TerminalTheme.green : TerminalTheme.textPrimary)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(isSelected ? TerminalTheme.green.opacity(0.14) : TerminalTheme.inputSurface)
                                        .cornerRadius(4)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 4)
                                                .stroke(isSelected ? TerminalTheme.green : TerminalTheme.border, lineWidth: 1)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.vertical, 1)
                        }

                        Menu {
                            ForEach(AIProfileTemplate.allCases) { template in
                                Button(action: { viewModel.addProfile(template: template) }) {
                                    Text(verbatim: template.localizedTitle)
                                }
                            }
                        } label: {
                            Label("New Profile", systemImage: "plus")
                                .font(TerminalTheme.font(size: 11, weight: .medium))
                        }
                        .fixedSize()

                        Button(action: { viewModel.deleteCurrentProfile() }) {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .destructive))
                        .disabled(!viewModel.canDeleteCurrentProfile)
                        .help("Delete Profile")
                        .accessibilityLabel("Delete Profile")
                    }

                    HStack(spacing: 8) {
                        keychainStatusBadge
                        Spacer()
                        HStack(spacing: 4) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 9.5))
                                .foregroundColor(TerminalTheme.cyan)
                            Text(verbatim: AIKeychainStore.defaultService)
                                .font(TerminalTheme.font(size: 10))
                                .foregroundColor(TerminalTheme.cyan)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(TerminalTheme.inputSurface)
                        .cornerRadius(4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(TerminalTheme.border, lineWidth: 1)
                        )
                    }
                }
            }

            // Card 2: Connection & Model Settings
            TerminalPanel(title: L10n.tr("AI Configuration")) {
                VStack(alignment: .leading, spacing: 11) {
                    HStack(alignment: .top, spacing: 12) {
                        labeledField(L10n.tr("Profile Name")) {
                            TextField("", text: $viewModel.profileName).terminalInput()
                        }
                        labeledField(L10n.tr("Model ID")) {
                            TextField("", text: $viewModel.model).terminalInput()
                        }
                    }

                    labeledField(L10n.tr("Base URL")) {
                        TextField("", text: $viewModel.baseURL).terminalInput()
                    }

                    labeledField(L10n.tr("API Key")) {
                        let placeholder = viewModel.hasSavedAPIKey
                            ? L10n.tr("Saved in Keychain — enter a new key to replace")
                            : L10n.tr("Enter API key")
                        HStack(spacing: 8) {
                            SecureField(placeholder, text: $viewModel.apiKey).terminalInput()
                            if viewModel.hasSavedAPIKey {
                                Button("Clear", role: .destructive) {
                                    viewModel.clearSavedAPIKey()
                                }
                                .buttonStyle(TerminalButtonStyle(variant: .destructive))
                            }
                        }
                    }

                    labeledField(L10n.tr("System Prompt")) {
                        TextField("", text: $viewModel.systemPrompt).terminalInput()
                    }

                    Rectangle()
                        .fill(TerminalTheme.border)
                        .frame(height: 1)
                        .padding(.top, 2)

                    HStack(alignment: .center, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            if let aiSaveFeedback = viewModel.aiSaveFeedback {
                                feedbackLine(aiSaveFeedback, succeeded: viewModel.aiSaveSucceeded == true)
                            }
                            if let connectionFeedback = viewModel.connectionFeedback {
                                feedbackLine(connectionFeedback, succeeded: viewModel.connectionSucceeded == true)
                            }
                            if viewModel.aiSaveFeedback == nil && viewModel.connectionFeedback == nil {
                                Text("Stored securely in macOS Keychain.")
                                    .font(TerminalTheme.font(size: 10.5))
                                    .foregroundColor(TerminalTheme.textMuted)
                            }
                        }

                        Spacer(minLength: 8)

                        if viewModel.isTestingConnection {
                            ProgressView()
                                .controlSize(.small)
                        }

                        Button(action: { viewModel.testConnection() }) {
                            if viewModel.isTestingConnection {
                                Text("Testing…")
                            } else {
                                Text("Test Connection")
                            }
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .amber))
                        .disabled(viewModel.isTestingConnection)

                        Button("Save") {
                            viewModel.saveAIConfiguration()
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .primary))
                        .keyboardShortcut(.defaultAction)
                    }
                }
            }

            // Card 3: Floating Panel Position Grid
            TerminalPanel(title: L10n.tr("Floating Panel Position"), accent: TerminalTheme.amber) {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: placementColumns, spacing: 8) {
                        ForEach(AIPanelPlacement.allCases) { placement in
                            let isSelected = viewModel.panelPlacement == placement
                            Button(action: { viewModel.setPanelPlacement(placement) }) {
                                VStack(spacing: 6) {
                                    Image(systemName: symbolName(for: placement))
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(isSelected ? TerminalTheme.amber : TerminalTheme.textSecondary)
                                    Text(verbatim: placement.localizedTitle)
                                        .font(TerminalTheme.font(size: 11, weight: isSelected ? .semibold : .regular))
                                        .foregroundColor(isSelected ? TerminalTheme.amber : TerminalTheme.textPrimary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 6)
                                .background(isSelected ? TerminalTheme.amber.opacity(0.14) : TerminalTheme.inputSurface)
                                .cornerRadius(6)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(isSelected ? TerminalTheme.amber : TerminalTheme.border, lineWidth: isSelected ? 1.5 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("When anchored to selected text, the panel automatically flips if near the screen edge and falls back near the mouse cursor when triggered via clipboard.")
                        .font(TerminalTheme.font(size: 11))
                        .foregroundColor(TerminalTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var keychainStatusBadge: some View {
        let icon: String
        let color: Color
        let label: String
        if viewModel.hasSavedAPIKey {
            icon = "checkmark.circle.fill"
            color = TerminalTheme.green
            label = L10n.tr("Configured in Keychain")
        } else if viewModel.isLocalEndpoint {
            icon = "server.rack"
            color = TerminalTheme.cyan
            label = L10n.tr("Local endpoint (API key optional)")
        } else {
            icon = "exclamationmark.triangle.fill"
            color = TerminalTheme.amber
            label = L10n.tr("Not configured")
        }

        return HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5))
                .foregroundColor(color)
            Text(verbatim: label)
                .font(TerminalTheme.font(size: 10.5, weight: .semibold))
                .foregroundColor(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.12))
        .cornerRadius(4)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(color.opacity(0.45), lineWidth: 1)
        )
    }

    private func feedbackLine(_ message: String, succeeded: Bool) -> some View {
        let color = succeeded ? TerminalTheme.green : TerminalTheme.red
        return HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 5, height: 5)
            Text(verbatim: "> \(message)")
                .font(TerminalTheme.font(size: 11))
                .foregroundColor(color)
                .lineLimit(2)
        }
    }

    private func symbolName(for placement: AIPanelPlacement) -> String {
        switch placement {
        case .belowSelection: return "arrow.down.to.line"
        case .aboveSelection: return "arrow.up.to.line"
        case .nearCursor: return "cursorarrow"
        case .bottomRight: return "arrow.down.right.square"
        case .topRight: return "arrow.up.right.square"
        case .center: return "viewfinder"
        }
    }

    // MARK: 2. Electronic Pets (Scalable Grid)

    private var petsDetail: some View {
        let columns = [GridItem(.adaptive(minimum: 122, maximum: 168), spacing: 10)]

        return VStack(alignment: .leading, spacing: 14) {
            TerminalPanel(title: L10n.tr("Pet Species")) {
                VStack(alignment: .leading, spacing: 10) {
                    LazyVGrid(columns: columns, spacing: 10) {
                        ForEach(PetSpecies.allCases) { species in
                            let isSelected = viewModel.selectedSpecies == species
                            Button(action: { viewModel.selectSpecies(species) }) {
                                VStack(spacing: 6) {
                                    Image(nsImage: PilotPetRenderer.previewImage(species: species, size: NSSize(width: 36, height: 36)))
                                        .interpolation(.none)
                                        .resizable()
                                        .frame(width: 36, height: 36)
                                    Text(verbatim: species.localizedName)
                                        .font(TerminalTheme.font(size: 11.5, weight: isSelected ? .semibold : .regular))
                                        .foregroundColor(isSelected ? TerminalTheme.green : TerminalTheme.textPrimary)
                                        .lineLimit(1)
                                    Text(verbatim: isSelected ? "[ACTIVE]" : "[\(species.rawValue)]")
                                        .font(TerminalTheme.font(size: 9.5))
                                        .foregroundColor(isSelected ? TerminalTheme.green : TerminalTheme.textMuted)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 6)
                                .background(isSelected ? TerminalTheme.green.opacity(0.10) : TerminalTheme.inputSurface)
                                .cornerRadius(6)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6)
                                        .stroke(isSelected ? TerminalTheme.green : TerminalTheme.border, lineWidth: isSelected ? 1.5 : 1)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Text("Tap the pet while idle to pet it (hearts + subtle haptic). Tap during an active task to jump straight back to that app.")
                        .font(TerminalTheme.font(size: 11))
                        .foregroundColor(TerminalTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            TerminalPanel(title: L10n.tr("Live Preview"), accent: TerminalTheme.amber) {
                HStack(spacing: 8) {
                    ForEach(PilotState.allCases, id: \.self) { state in
                        Button(action: { viewModel.previewPetState(state) }) {
                            Text(verbatim: state.rawValue)
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(TerminalButtonStyle(variant: buttonVariant(for: state)))
                    }
                }
            }
        }
    }

    // MARK: 3. Status Bus & Hooks (Plain-Language Guides)

    private var integrationsDetail: some View {
        VStack(alignment: .leading, spacing: 14) {
            TerminalPanel(title: L10n.tr("Socket Path"), subtitle: "barpilot.sock") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("A local Unix socket that receives one-line JSON status updates from your terminal, build scripts, or AI agents. Nothing leaves your Mac.")
                        .font(TerminalTheme.font(size: 11))
                        .foregroundColor(TerminalTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Text(verbatim: viewModel.socketPath)
                            .font(TerminalTheme.font(size: 11))
                            .foregroundColor(TerminalTheme.cyan)
                            .textSelection(.enabled)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(TerminalTheme.inputSurface)
                            .cornerRadius(4)
                            .overlay(
                                RoundedRectangle(cornerRadius: 4)
                                    .stroke(TerminalTheme.border, lineWidth: 1)
                            )
                        Button(action: { viewModel.copyTestCommand() }) {
                            if viewModel.copiedSnippet == .testCommand {
                                Text("Copied")
                            } else {
                                Text("Copy Test Command")
                            }
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .primary))
                    }
                }
            }

            TerminalPanel(title: L10n.tr("zsh Hook"), accent: TerminalTheme.amber, subtitle: "~/.zshrc") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Automatically watches terminal commands taking longer than 5 seconds: shows working while running, notifies done or error when finished, and tapping the pet brings your terminal back to front. Paste the copied line into ~/.zshrc and restart your shell.")
                        .font(TerminalTheme.font(size: 11))
                        .foregroundColor(TerminalTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    codeBox(viewModel.zshHookSnippet)

                    HStack {
                        if viewModel.integrationFeedbackTarget == .zshHook,
                           let integrationFeedback = viewModel.integrationFeedback {
                            feedbackLine(integrationFeedback, succeeded: viewModel.integrationSucceeded == true)
                        }
                        Spacer()
                        Button(action: { viewModel.copyZshHookCommand() }) {
                            if viewModel.copiedSnippet == .zshHook {
                                Text("Copied")
                            } else {
                                Text("Copy zsh Hook")
                            }
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .amber))
                    }
                }
            }

            TerminalPanel(title: L10n.tr("AI Agent Hooks"), accent: TerminalTheme.cyan, subtitle: viewModel.selectedAgentHook.configPath) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Claude Code, Codex, and Antigravity share the unified agent-hook.sh script with separate Status Bus sources, so multiple agents can run together without overwriting each other.")
                        .font(TerminalTheme.font(size: 11))
                        .foregroundColor(TerminalTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        ForEach(AIAgentHookTarget.allCases) { target in
                            let isSelected = viewModel.selectedAgentHook == target
                            Button(action: { viewModel.selectedAgentHook = target }) {
                                Text(verbatim: target.displayName)
                                    .font(TerminalTheme.font(size: 11, weight: isSelected ? .semibold : .regular))
                                    .foregroundColor(isSelected ? TerminalTheme.canvas : TerminalTheme.textPrimary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(isSelected ? TerminalTheme.cyan : TerminalTheme.inputSurface)
                                    .cornerRadius(4)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4)
                                            .stroke(isSelected ? TerminalTheme.cyan : TerminalTheme.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }

                    Text(verbatim: "> \(viewModel.selectedAgentHook.localizedHint)")
                        .font(TerminalTheme.font(size: 10.5))
                        .foregroundColor(TerminalTheme.amber)
                        .fixedSize(horizontal: false, vertical: true)

                    codeBox(viewModel.agentHookSnippet(for: viewModel.selectedAgentHook))

                    HStack {
                        if viewModel.integrationFeedbackTarget == .agentHook,
                           let integrationFeedback = viewModel.integrationFeedback {
                            feedbackLine(integrationFeedback, succeeded: viewModel.integrationSucceeded == true)
                        }
                        Spacer()
                        Button(action: { viewModel.copyAgentHookConfig() }) {
                            if viewModel.copiedSnippet == .agentHook {
                                Text("Copied")
                            } else {
                                Text("Copy Hook Config")
                            }
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .primary))
                    }
                }
            }
        }
    }

    // MARK: 4. Widgets (Open-Meteo Weather)

    private var widgetsDetail: some View {
        VStack(alignment: .leading, spacing: 14) {
            TerminalPanel(title: L10n.tr("Weather"), subtitle: "Open-Meteo") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Uses free keyless Open-Meteo forecasts with native SF Symbols icons. Set a city below, or leave empty to use automatic coarse IP location — no macOS Location permission required.")
                        .font(TerminalTheme.font(size: 11))
                        .foregroundColor(TerminalTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)

                    labeledField(L10n.tr("City")) {
                        HStack(spacing: 8) {
                            TextField(L10n.tr("e.g. Shanghai, Tokyo, San Francisco"), text: $viewModel.weatherCityQuery)
                                .terminalInput()
                            Button(action: { viewModel.saveWeatherCity() }) {
                                if viewModel.isLookingUpWeather {
                                    Text("Searching…")
                                } else {
                                    Text("Save City")
                                }
                            }
                            .buttonStyle(TerminalButtonStyle(variant: .primary))
                            .disabled(viewModel.isLookingUpWeather)

                            Button("Auto (IP)") {
                                viewModel.useAutomaticWeatherLocation()
                            }
                            .buttonStyle(TerminalButtonStyle(variant: .standard))
                        }
                    }

                    HStack(spacing: 8) {
                        Text("Current Mode:")
                            .font(TerminalTheme.font(size: 11))
                            .foregroundColor(TerminalTheme.textSecondary)
                        if viewModel.weatherSavedCity.isEmpty {
                            Text("Automatic IP Location")
                                .font(TerminalTheme.font(size: 11, weight: .semibold))
                                .foregroundColor(TerminalTheme.amber)
                        } else {
                            Text(verbatim: viewModel.weatherSavedCity)
                                .font(TerminalTheme.font(size: 11, weight: .semibold))
                                .foregroundColor(TerminalTheme.green)
                        }
                    }

                    labeledField(L10n.tr("Units")) {
                        Picker("", selection: Binding(
                            get: { viewModel.weatherUnit },
                            set: { viewModel.setWeatherUnit($0) }
                        )) {
                            ForEach(WeatherUnit.allCases) { unit in
                                Text(verbatim: unit.displaySymbol).tag(unit)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .frame(width: 140)
                    }

                    if let weatherFeedback = viewModel.weatherFeedback {
                        Text(verbatim: "> \(weatherFeedback)")
                            .font(TerminalTheme.font(size: 11))
                            .foregroundColor(viewModel.weatherSucceeded == true ? TerminalTheme.green : TerminalTheme.red)
                    }
                }
            }
        }
    }

    // MARK: 5. Layout & Preset

    private var layoutDetail: some View {
        VStack(alignment: .leading, spacing: 14) {
            TerminalPanel(title: L10n.tr("Layout Configuration")) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: "$ cat \(standardConfigPath)")
                        .font(TerminalTheme.font(size: 11))
                        .foregroundColor(TerminalTheme.cyan)
                        .textSelection(.enabled)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(TerminalTheme.inputSurface)
                        .cornerRadius(4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(TerminalTheme.border, lineWidth: 1)
                        )

                    HStack(spacing: 8) {
                        Button("Customize Touch Bar…") {
                            viewModel.openCustomizer()
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .primary))

                        Button("Open Config Folder") {
                            viewModel.openConfigDirectory()
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .standard))

                        Button("Reload Configuration") {
                            viewModel.reloadConfiguration()
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .standard))
                    }

                    HStack {
                        Text("Tip: resetting backs up your existing items.json to items.backup.json first.")
                            .font(TerminalTheme.font(size: 10.5))
                            .foregroundColor(TerminalTheme.textSecondary)
                        Spacer()
                        Button("Reset to Default Layout", role: .destructive) {
                            showingResetAlert = true
                        }
                        .buttonStyle(TerminalButtonStyle(variant: .destructive))
                    }

                    if let layoutFeedback = viewModel.layoutFeedback {
                        feedbackLine(layoutFeedback, succeeded: viewModel.layoutSucceeded == true)
                    }
                }
            }
        }
    }

    // MARK: Shared Helpers

    private func codeBox(_ text: String) -> some View {
        Text(verbatim: text)
            .font(TerminalTheme.font(size: 10.5))
            .foregroundColor(TerminalTheme.green)
            .textSelection(.enabled)
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(TerminalTheme.inputSurface)
            .cornerRadius(4)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(TerminalTheme.border, lineWidth: 1)
            )
    }

    private func labeledField<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "> \(label)")
                .font(TerminalTheme.font(size: 11, weight: .medium))
                .foregroundColor(TerminalTheme.textSecondary)
            field()
        }
    }

    private func buttonVariant(for state: PilotState) -> TerminalButtonStyle.Variant {
        switch state {
        case .idle: return .standard
        case .working: return .primary
        case .waiting: return .amber
        case .done: return .primary
        case .error: return .destructive
        }
    }
}
