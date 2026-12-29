//
//  SupportHelpers.swift
//  BarPilot
//
//  Created by Anton Palgunov on 13/04/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import AppKit
import Foundation

enum AppPaths {
    static let supportDirectoryURL: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("BarPilot", isDirectory: true)

    static let supportDirectoryPath: String = supportDirectoryURL.path
    static let standardPresetURL: URL = supportDirectoryURL.appendingPathComponent("items.json")
    static let standardPresetPath: String = standardPresetURL.path
    static let statusBusSocketPath: String = supportDirectoryURL.appendingPathComponent("barpilot.sock").path
    static let hooksDirectoryURL: URL = supportDirectoryURL.appendingPathComponent("hooks", isDirectory: true)
}

extension String {
    var ifNotEmpty: String? {
        isEmpty ? nil : self
    }

    var hexColor: NSColor? {
        let hex = trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard let int = UInt32(hex, radix: 16) else { return nil }
        let r, g, b, a: UInt32
        switch hex.count {
        case 3: // RGB (12-bit)
            (r, g, b, a) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17, 255)
        case 6: // RGB (24-bit)
            (r, g, b, a) = (int >> 16, int >> 8 & 0xFF, int & 0xFF, 255)
        case 8: // RGBA (32-bit)
            (r, g, b, a) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            return nil
        }
        return NSColor(srgbRed: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: CGFloat(a) / 255)
    }
}

extension NSImage {
    func resize(maxSize: NSSize) -> NSImage {
        guard size.width > 0, size.height > 0, maxSize.width > 0, maxSize.height > 0 else {
            return self
        }
        let ratio = min(maxSize.width / size.width, maxSize.height / size.height)
        let newSize = NSSize(width: max(1, Int(size.width * ratio)), height: max(1, Int(size.height * ratio)))
        var imageRect = NSRect(origin: .zero, size: size)
        guard let imageRef = cgImage(forProposedRect: &imageRect, context: nil, hints: nil) else {
            return self
        }
        return NSImage(cgImage: imageRef, size: newSize)
    }
}

extension NSWorkspace {
    /// Replacement for the deprecated launchApplication(withBundleIdentifier:options:...) (macOS 11).
    /// Default OpenConfiguration activates the app, matching the old `.default` launch option.
    func launchApplication(bundleIdentifier: String) {
        guard let url = urlForApplication(withBundleIdentifier: bundleIdentifier) else { return }
        openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }
}

extension Process {
    static var userShellPath: String {
        getenv("SHELL").map { String(cString: $0) } ?? "/bin/bash"
    }

    @discardableResult
    static func launchExecutable(_ path: String, arguments: [String] = []) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = arguments
        do {
            try task.run()
            return true
        } catch {
            NSLog("BarPilot: failed to launch %@: %@", path, error.localizedDescription)
            return false
        }
    }
}
