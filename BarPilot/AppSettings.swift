import Foundation

struct AppSettings {
    @UserDefault(key: "com.coldwave96.BarPilot.settings.showControlStrip", defaultValue: false)
    static var showControlStripState: Bool
    
    @UserDefault(key: "com.coldwave96.BarPilot.settings.hapticFeedback", defaultValue: true)
    static var hapticFeedbackState: Bool
    
    @UserDefault(key: "com.coldwave96.BarPilot.settings.multitouchGestures", defaultValue: true)
    static var multitouchGestures: Bool
    
    @UserDefault(key: "com.coldwave96.BarPilot.blackListedApps", defaultValue: [])
    static var blacklistedAppIds: [String]
    
    @UserDefault(key: "com.coldwave96.BarPilot.dock.persistent", defaultValue: [])
    static var dockPersistentAppIds: [String]

    // Non-secret AI configuration. API key is NEVER stored in UserDefaults; it lives in macOS Keychain.
    @UserDefault(key: "com.coldwave96.BarPilot.ai.baseURL", defaultValue: "https://api.openai.com/v1")
    static var aiBaseURL: String

    @UserDefault(key: "com.coldwave96.BarPilot.ai.model", defaultValue: "gpt-4o-mini")
    static var aiModel: String

    @UserDefault(key: "com.coldwave96.BarPilot.ai.systemPrompt", defaultValue: "You are a concise, helpful macOS assistant. Return clean, directly usable output.")
    static var aiSystemPrompt: String

    /// App language: follow the system (default), English or Simplified Chinese. Stored under
    /// `L10n.languageDefaultsKey`; setting it also syncs `AppleLanguages` and refreshes the UI
    /// immediately (see Localization.swift).
    static var language: AppLanguage {
        get { L10n.language }
        set { L10n.setLanguage(newValue) }
    }
}

@propertyWrapper
struct UserDefault<T> {
    let key: String
    let defaultValue: T
    var wrappedValue: T {
        get {
            return UserDefaults.standard.object(forKey: key) as? T ?? defaultValue
        }
        set {
            UserDefaults.standard.set(newValue, forKey: key)
            UserDefaults.standard.synchronize()
        }
    }
}
