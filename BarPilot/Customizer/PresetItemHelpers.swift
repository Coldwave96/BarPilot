//
//  PresetItemHelpers.swift
//  BarPilot
//
//  Shared item display, image-resolution, and color helpers used across Customizer views.
//

import AppKit
import SwiftUI

extension PresetItem {
    var typeInfo: ItemTypeInfo? { ItemCatalog.info(for: type) }

    var symbolName: String { typeInfo?.symbolName ?? "questionmark.square" }

    /// Localized type name; for unknown types the raw JSON "type" value is shown as it is.
    var typeDisplayName: String {
        typeInfo.map { L10n.tr($0.displayName) } ?? (type.isEmpty ? NSLocalizedString("Unknown", bundle: L10n.bundle, comment: "Item without a type") : type)
    }

    /// The configured title, if any.
    var configuredTitle: String? {
        guard let title = json["title"]?.stringValue, !title.isEmpty else { return nil }
        return title
    }

    /// Title used in lists and chips: the item's own title (shown verbatim, never translated),
    /// else the type's display name.
    var listTitle: String { configuredTitle ?? typeDisplayName }

    /// The icon named by `"image": {"icon": …}`, if present and installed.
    var iconImage: NSImage? {
        json["image"]?.objectValue?["icon"]?.stringValue.flatMap { IconLibrary.image(named: $0) }
    }

    /// A group with `"style": "icon"`: shown on the bar as its icon only, without the title.
    var isIconGroup: Bool { type == "group" && json["style"]?.stringValue == "icon" }

    /// Default icon drawn by built-in types (or icon groups) when `"image"` is omitted.
    var previewImage: NSImage? {
        guard json["image"] == nil else { return nil }
        if isIconGroup { return IconLibrary.image(named: "folder") }
        return IconLibrary.builtInDefaults[type].flatMap { IconLibrary.image(named: $0) }
    }

    /// Decoded `"image": {"base64": …}`, if present and valid.
    var embeddedImage: NSImage? {
        guard let base64 = json["image"]?.objectValue?["base64"]?.stringValue else { return nil }
        return EmbeddedImageCache.image(forBase64: base64)
    }

    /// Resolved `"image"` matching `ItemsParsing.Source.image` priority: `icon` → `systemName` → `base64` → `filePath`.
    var resolvedImage: NSImage? {
        guard let imageObject = json["image"]?.objectValue else { return nil }
        if let iconName = imageObject["icon"]?.stringValue {
            return IconLibrary.image(named: iconName)
        }
        if let systemName = imageObject["systemName"]?.stringValue,
           let symbol = NSImage(systemSymbolName: systemName, accessibilityDescription: nil) {
            symbol.isTemplate = true
            return symbol.withSymbolConfiguration(.init(pointSize: 15, weight: .regular)) ?? symbol
        }
        if let embedded = embeddedImage { return embedded }
        guard let rawPath = imageObject["filePath"]?.stringValue, !rawPath.isEmpty else { return nil }
        return EmbeddedImageCache.image(forFilePath: rawPath)
    }
}

/// Decoding a large base64 image or reading a disk icon on every SwiftUI body pass would be wasteful.
enum EmbeddedImageCache {
    private static let base64Cache = NSCache<NSString, NSImage>()
    private static let pathCache = NSCache<NSString, NSImage>()

    static func image(forBase64 base64: String) -> NSImage? {
        let key = base64 as NSString
        if let hit = base64Cache.object(forKey: key) { return hit }
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              let image = NSImage(data: data) else { return nil }
        base64Cache.setObject(image, forKey: key)
        return image
    }

    static func image(forFilePath path: String) -> NSImage? {
        let expanded = (path as NSString).expandingTildeInPath
        let key = expanded as NSString
        if let hit = pathCache.object(forKey: key) { return hit }
        guard let image = NSImage(contentsOfFile: expanded) else { return nil }
        pathCache.setObject(image, forKey: key)
        return image
    }
}

/// Parsing and writing of the "#RRGGBB" strings used by the "background" parameter.
enum HexColor {
    static func color(from string: String) -> Color? {
        string.hexColor.map(Color.init)
    }

    /// "#RRGGBB" (opacity is not editable in the UI).
    static func string(from color: Color) -> String {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? .black
        func byte(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(ns.redComponent), byte(ns.greenComponent), byte(ns.blueComponent))
    }
}
