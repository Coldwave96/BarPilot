//
//  AIKeychainStore.swift
//  BarPilot
//
//  Stores BYOK AI API keys exclusively in the macOS login Keychain under service
//  "com.coldwave96.BarPilot.ai", supporting per-profile account isolation,
//  prompt-free metadata existence checks, ACL-refreshing saves, and session caching.
//

import Foundation
import Security

enum AIKeychainError: LocalizedError, Equatable {
    case unexpectedStatus(OSStatus)

    var errorDescription: String? {
        switch self {
        case let .unexpectedStatus(status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))"
        }
    }
}

protocol AIKeychainStoring {
    func saveAPIKey(_ apiKey: String, account: String?) throws
    func loadAPIKey(account: String?) -> String?
    func hasAPIKey(account: String?) -> Bool
    func deleteAPIKey(account: String?) throws
}

final class AIKeychainStore: AIKeychainStoring {
    static let defaultService = "com.coldwave96.BarPilot.ai"
    static let defaultAccount = "apiKey"
    static let shared = AIKeychainStore()

    let service: String
    let account: String

    private let opLock = NSLock()
    private let cacheLock = NSLock()
    private var memoryCache: [String: String] = [:]

    init(service: String = AIKeychainStore.defaultService, account: String = AIKeychainStore.defaultAccount) {
        self.service = service
        self.account = account
    }

    private func resolvedAccount(_ account: String?) -> String {
        let trimmed = account?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed?.isEmpty == false) ? trimmed! : self.account
    }

    func saveAPIKey(_ apiKey: String, account: String? = nil) throws {
        let targetAccount = resolvedAccount(account)
        let trimmed = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            try deleteAPIKey(account: targetAccount)
            return
        }

        let data = Data(trimmed.utf8)
        let matchQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: targetAccount,
        ]

        // Serialize delete + add and evict the cache right after delete succeeds so
        // a failing SecItemAdd never leaves a deleted key cached in memory.
        opLock.lock()
        defer { opLock.unlock() }

        let deleteStatus = SecItemDelete(matchQuery as CFDictionary)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
            throw AIKeychainError.unexpectedStatus(deleteStatus)
        }

        cacheLock.lock()
        memoryCache.removeValue(forKey: targetAccount)
        cacheLock.unlock()

        var addQuery = matchQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock

        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw AIKeychainError.unexpectedStatus(addStatus)
        }

        cacheLock.lock()
        memoryCache[targetAccount] = trimmed
        cacheLock.unlock()
    }

    /// Checks whether an API key exists in Keychain using a metadata-only query
    /// (without kSecReturnData), so macOS does NOT show a password prompt.
    func hasAPIKey(account: String? = nil) -> Bool {
        let targetAccount = resolvedAccount(account)
        cacheLock.lock()
        let cached = memoryCache[targetAccount]
        cacheLock.unlock()
        if let cached, !cached.isEmpty {
            return true
        }

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: targetAccount,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        return status == errSecSuccess
    }

    func loadAPIKey(account: String? = nil) -> String? {
        let targetAccount = resolvedAccount(account)
        cacheLock.lock()
        if let cached = memoryCache[targetAccount] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: targetAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else {
            return nil
        }

        cacheLock.lock()
        memoryCache[targetAccount] = key
        cacheLock.unlock()
        return key
    }

    func deleteAPIKey(account: String? = nil) throws {
        let targetAccount = resolvedAccount(account)
        opLock.lock()
        defer { opLock.unlock() }

        cacheLock.lock()
        memoryCache.removeValue(forKey: targetAccount)
        cacheLock.unlock()

        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: targetAccount,
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw AIKeychainError.unexpectedStatus(status)
        }
    }
}
