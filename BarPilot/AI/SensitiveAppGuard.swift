//
//  SensitiveAppGuard.swift
//  BarPilot
//
//  Blocks AI clipboard actions while password managers or Keychain Access are frontmost.
//

import AppKit
import Foundation

enum SensitiveAppGuard {
    static let blockedBundleIdentifiers: Set<String> = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.agilebits.onepassword-osx",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.passwords",
        "com.lastpass.lastpass",
        "com.dashlane.dashlane",
        "org.keepassxc.keepassxc",
        "com.enpass.enpass",
        "com.nordpass.macos.nordpass",
    ]

    static let blockedBundlePrefixes: [String] = [
        "com.1password.",
        "com.agilebits.onepassword",
    ]

    static func blockedAppName(bundleIdentifier: String?, localizedName: String?) -> String? {
        guard let rawId = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawId.isEmpty else {
            return nil
        }
        let lower = rawId.lowercased()
        let isBlocked = blockedBundleIdentifiers.contains(lower)
            || blockedBundlePrefixes.contains(where: { lower.hasPrefix($0) })
        guard isBlocked else { return nil }
        let name = localizedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (name?.isEmpty == false) ? name : rawId
    }

    static func frontmostBlockedApp() -> String? {
        let app = NSWorkspace.shared.frontmostApplication
        return blockedAppName(bundleIdentifier: app?.bundleIdentifier, localizedName: app?.localizedName)
    }
}
