//
//  AIProfile.swift
//  BarPilot
//
//  Multi-provider BYOK AI profile model and persistence store.
//  Non-secret profile fields are stored in UserDefaults; API keys remain strictly
//  isolated per profile in macOS Keychain under service "com.coldwave96.BarPilot.ai".
//

import Foundation

struct AIProfile: Codable, Identifiable, Equatable {
    static let defaultID = "default"

    let id: String
    var name: String
    var baseURL: String
    var model: String
    var systemPrompt: String

    var keychainAccount: String {
        id == Self.defaultID ? AIKeychainStore.defaultAccount : "apiKey.\(id)"
    }

    var aiConfig: AIConfig {
        AIConfig(baseURL: baseURL, model: model, systemPrompt: systemPrompt)
    }
}

enum AIProfileTemplate: String, CaseIterable, Identifiable {
    case openAI
    case deepSeek
    case ollama
    case custom

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .openAI: return "OpenAI"
        case .deepSeek: return "DeepSeek"
        case .ollama: return L10n.tr("Ollama (Local)")
        case .custom: return L10n.tr("Custom")
        }
    }

    func makeProfile(id: String = UUID().uuidString.lowercased()) -> AIProfile {
        let (baseURL, model): (String, String)
        switch self {
        case .openAI:
            (baseURL, model) = ("https://api.openai.com/v1", "gpt-4o-mini")
        case .deepSeek:
            (baseURL, model) = ("https://api.deepseek.com/v1", "deepseek-chat")
        case .ollama:
            (baseURL, model) = ("http://localhost:11434/v1", "llama3.2")
        case .custom:
            (baseURL, model) = (AIConfig.defaultBaseURL, AIConfig.defaultModel)
        }
        return AIProfile(
            id: id,
            name: localizedTitle,
            baseURL: baseURL,
            model: model,
            systemPrompt: AIConfig.defaultSystemPrompt
        )
    }
}

final class AIProfileStore {
    static let shared = AIProfileStore()

    static let profilesDefaultsKey = "com.coldwave96.BarPilot.ai.profiles"
    static let activeProfileIDKey = "com.coldwave96.BarPilot.ai.activeProfileId"
    static let legacyBaseURLKey = "com.coldwave96.BarPilot.ai.baseURL"
    static let legacyModelKey = "com.coldwave96.BarPilot.ai.model"
    static let legacySystemPromptKey = "com.coldwave96.BarPilot.ai.systemPrompt"

    private let defaults: UserDefaults
    private let keychain: AIKeychainStoring

    init(defaults: UserDefaults = .standard, keychain: AIKeychainStoring = AIKeychainStore.shared) {
        self.defaults = defaults
        self.keychain = keychain
    }

    func loadProfiles() -> [AIProfile] {
        if let data = defaults.data(forKey: Self.profilesDefaultsKey),
           let decoded = try? JSONDecoder().decode([AIProfile].self, from: data),
           !decoded.isEmpty {
            return decoded
        }

        // Seamless first-run migration from single-config v0.1.0 UserDefaults keys.
        let migratedBaseURL = nonEmpty(defaults.string(forKey: Self.legacyBaseURLKey)) ?? AIConfig.defaultBaseURL
        let migratedModel = nonEmpty(defaults.string(forKey: Self.legacyModelKey)) ?? AIConfig.defaultModel
        let migratedSystemPrompt = defaults.string(forKey: Self.legacySystemPromptKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? AIConfig.defaultSystemPrompt

        let initial = AIProfile(
            id: AIProfile.defaultID,
            name: L10n.tr("Default"),
            baseURL: migratedBaseURL,
            model: migratedModel,
            systemPrompt: migratedSystemPrompt
        )
        saveProfiles([initial])
        defaults.set(initial.id, forKey: Self.activeProfileIDKey)
        return [initial]
    }

    var activeProfile: AIProfile {
        let profiles = loadProfiles()
        if let activeID = defaults.string(forKey: Self.activeProfileIDKey),
           let match = profiles.first(where: { $0.id == activeID }) {
            return match
        }
        let fallback = profiles[0]
        defaults.set(fallback.id, forKey: Self.activeProfileIDKey)
        syncLegacyDefaults(with: fallback)
        return fallback
    }

    @discardableResult
    func selectProfile(id: String) -> AIProfile {
        let profiles = loadProfiles()
        guard let target = profiles.first(where: { $0.id == id }) else {
            return activeProfile
        }
        defaults.set(target.id, forKey: Self.activeProfileIDKey)
        syncLegacyDefaults(with: target)
        return target
    }

    @discardableResult
    func upsert(_ profile: AIProfile) -> AIProfile {
        let normalized = AIProfile(
            id: profile.id,
            name: nonEmpty(profile.name) ?? L10n.tr("Default"),
            baseURL: nonEmpty(profile.baseURL) ?? AIConfig.defaultBaseURL,
            model: nonEmpty(profile.model) ?? AIConfig.defaultModel,
            systemPrompt: profile.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        var profiles = loadProfiles()
        if let index = profiles.firstIndex(where: { $0.id == normalized.id }) {
            profiles[index] = normalized
        } else {
            profiles.append(normalized)
        }
        saveProfiles(profiles)
        if defaults.string(forKey: Self.activeProfileIDKey) == normalized.id {
            syncLegacyDefaults(with: normalized)
        }
        return normalized
    }

    @discardableResult
    func addProfile(from template: AIProfileTemplate) -> AIProfile {
        var profiles = loadProfiles()
        var created = template.makeProfile()
        let baseName = created.name
        if profiles.contains(where: { $0.name == baseName }) {
            var suffix = 2
            while profiles.contains(where: { $0.name == "\(baseName) \(suffix)" }) {
                suffix += 1
            }
            created.name = "\(baseName) \(suffix)"
        }
        profiles.append(created)
        saveProfiles(profiles)
        defaults.set(created.id, forKey: Self.activeProfileIDKey)
        syncLegacyDefaults(with: created)
        return created
    }

    @discardableResult
    func deleteProfile(id: String) -> AIProfile {
        var profiles = loadProfiles()
        guard profiles.count > 1, let index = profiles.firstIndex(where: { $0.id == id }) else {
            return activeProfile
        }
        let currentActiveID = defaults.string(forKey: Self.activeProfileIDKey)
        let removed = profiles.remove(at: index)
        try? keychain.deleteAPIKey(account: removed.keychainAccount)
        saveProfiles(profiles)

        if let currentActiveID,
           currentActiveID != removed.id,
           let stillActive = profiles.first(where: { $0.id == currentActiveID }) {
            return stillActive
        }

        let next = profiles[min(index, profiles.count - 1)]
        defaults.set(next.id, forKey: Self.activeProfileIDKey)
        syncLegacyDefaults(with: next)
        return next
    }

    func hasAPIKey(for profile: AIProfile) -> Bool {
        keychain.hasAPIKey(account: profile.keychainAccount)
    }

    func loadAPIKey(for profile: AIProfile) -> String? {
        keychain.loadAPIKey(account: profile.keychainAccount)
    }

    func saveAPIKey(_ apiKey: String, for profile: AIProfile) throws {
        try keychain.saveAPIKey(apiKey, account: profile.keychainAccount)
    }

    func deleteAPIKey(for profile: AIProfile) throws {
        try keychain.deleteAPIKey(account: profile.keychainAccount)
    }

    private func saveProfiles(_ profiles: [AIProfile]) {
        if let data = try? JSONEncoder().encode(profiles) {
            defaults.set(data, forKey: Self.profilesDefaultsKey)
        }
    }

    private func syncLegacyDefaults(with profile: AIProfile) {
        defaults.set(profile.baseURL, forKey: Self.legacyBaseURLKey)
        defaults.set(profile.model, forKey: Self.legacyModelKey)
        defaults.set(profile.systemPrompt, forKey: Self.legacySystemPromptKey)
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }
}
