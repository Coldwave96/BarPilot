//
//  IconLibrary.swift
//  BarPilot
//
//  The bundled outline icon set (assets/icons/*.svg, compiled into Assets.xcassets/Icons by
//  assets/icons/build-assets.py) and the helpers that put those icons on the Touch Bar.
//  Every helper degrades to the previous asset/emoji while an icon asset is missing, so a button
//  is never empty.
//

import AppKit

enum IconCategory: String, CaseIterable {
    case system = "System"
    case media = "Media"
    case widgets = "Widgets"
    case weather = "Weather"
    case general = "General"
}

struct IconInfo: Identifiable, Hashable {
    let name: String
    let title: String
    let category: IconCategory
    var id: String { name }

    init(_ name: String, _ title: String, _ category: IconCategory) {
        self.name = name
        self.title = title
        self.category = category
    }
}

enum IconLibrary {
    /// Same content and order as assets/icons/manifest.json; IconLibraryTests keeps the two in sync.
    /// A Swift list (rather than a bundled copy of the manifest) because the unit-test process has no
    /// app bundle, and the decoding tests need the names there.
    static let all: [IconInfo] = [
        IconInfo("brightness-down", "Brightness Down", .system),
        IconInfo("brightness-up", "Brightness Up", .system),
        IconInfo("keyboard-light-down", "Keyboard Light Down", .system),
        IconInfo("keyboard-light-up", "Keyboard Light Up", .system),
        IconInfo("display-sleep", "Display Sleep", .system),
        IconInfo("sleep", "Sleep", .system),
        IconInfo("dnd-on", "Do Not Disturb On", .system),
        IconInfo("dnd-off", "Do Not Disturb Off", .system),
        IconInfo("dark-mode-on", "Dark Mode On", .system),
        IconInfo("dark-mode-off", "Dark Mode Off", .system),
        IconInfo("night-shift-on", "Night Shift On", .system),
        IconInfo("night-shift-off", "Night Shift Off", .system),
        IconInfo("sidecar-on", "iPad Display On", .system),
        IconInfo("sidecar-off", "iPad Display Off", .system),
        IconInfo("eject", "Eject", .system),
        IconInfo("eject-done", "Ejected", .system),
        IconInfo("delete", "Delete", .system),
        IconInfo("close", "Close", .system),
        IconInfo("power", "Power", .system),
        IconInfo("lock", "Lock", .system),
        IconInfo("gear", "Settings", .system),
        IconInfo("keyboard", "Keyboard", .system),
        IconInfo("app-grid", "Apps", .system),
        IconInfo("cpu", "CPU", .system),
        IconInfo("hourglass", "Loading", .system),
        IconInfo("volume-down", "Volume Down", .media),
        IconInfo("volume-up", "Volume Up", .media),
        IconInfo("volume-mute", "Mute", .media),
        IconInfo("previous", "Previous", .media),
        IconInfo("play-pause", "Play / Pause", .media),
        IconInfo("next", "Next", .media),
        IconInfo("play", "Play", .media),
        IconInfo("pause", "Pause", .media),
        IconInfo("music-note", "Music", .media),
        IconInfo("microphone", "Microphone", .media),
        IconInfo("headphones", "Headphones", .media),
        IconInfo("battery", "Battery", .widgets),
        IconInfo("battery-charging", "Battery Charging", .widgets),
        IconInfo("bolt", "Bolt", .widgets),
        IconInfo("airpod-left", "AirPod Left", .widgets),
        IconInfo("airpod-right", "AirPod Right", .widgets),
        IconInfo("airpods-case", "AirPods Case", .widgets),
        IconInfo("mouse", "Mouse", .widgets),
        IconInfo("clock", "Clock", .widgets),
        IconInfo("timer", "Timer", .widgets),
        IconInfo("calendar", "Calendar", .widgets),
        IconInfo("weather-clear-day", "Sunny", .weather),
        IconInfo("weather-clear-night", "Clear Night", .weather),
        IconInfo("weather-partly-cloudy", "Partly Cloudy", .weather),
        IconInfo("weather-cloudy", "Cloudy", .weather),
        IconInfo("weather-drizzle", "Drizzle", .weather),
        IconInfo("weather-rain", "Rain", .weather),
        IconInfo("weather-thunder", "Thunderstorm", .weather),
        IconInfo("weather-snow", "Snow", .weather),
        IconInfo("weather-fog", "Fog", .weather),
        IconInfo("thermometer", "Temperature", .weather),
        IconInfo("network-up", "Upload", .widgets),
        IconInfo("network-down", "Download", .widgets),
        IconInfo("currency", "Currency", .widgets),
        IconInfo("globe", "Globe", .general),
        IconInfo("wifi", "Wi-Fi", .general),
        IconInfo("star", "Star", .general),
        IconInfo("heart", "Heart", .general),
        IconInfo("home", "Home", .general),
        IconInfo("folder", "Folder", .general),
        IconInfo("document", "Document", .general),
        IconInfo("terminal", "Terminal", .general),
        IconInfo("code", "Code", .general),
        IconInfo("mail", "Mail", .general),
        IconInfo("message", "Message", .general),
        IconInfo("magnifier", "Search", .general),
        IconInfo("camera", "Camera", .general),
        IconInfo("lightbulb", "Idea", .general),
        IconInfo("link", "Link", .general),
        IconInfo("bookmark", "Bookmark", .general),
        IconInfo("trash", "Trash", .general),
        IconInfo("bell", "Bell", .general),
        IconInfo("download", "Download File", .general),
        IconInfo("refresh", "Refresh", .general),
        IconInfo("user", "User", .general),
        IconInfo("flag", "Flag", .general),
        IconInfo("map-pin", "Location", .general),
    ]

    private static let byName: [String: IconInfo] = Dictionary(uniqueKeysWithValues: all.map { ($0.name, $0) })

    static func info(for name: String) -> IconInfo? { byName[name] }

    // MARK: Loading

    /// Native symbols used by system controls and widgets.
    static let systemSymbols: [String: String] = [
        "brightness-down": "sun.min",
        "brightness-up": "sun.max",
        "keyboard-light-down": "light.min",
        "keyboard-light-up": "light.max",
        "display-sleep": "display",
        "sleep": "moon.zzz",
        "dnd-on": "moon.fill",
        "dnd-off": "moon",
        "dark-mode-on": "circle.lefthalf.filled",
        "dark-mode-off": "sun.max",
        "night-shift-on": "moon.stars.fill",
        "night-shift-off": "moon.stars",
        "sidecar-on": "ipad",
        "sidecar-off": "ipad",
        "eject": "eject",
        "eject-done": "checkmark.circle",
        "delete": "delete.right",
        "close": "xmark",
        "power": "power",
        "lock": "lock",
        "gear": "gearshape",
        "keyboard": "keyboard",
        "app-grid": "square.grid.2x2",
        "cpu": "cpu",
        "hourglass": "hourglass",
        "volume-down": "speaker.wave.1",
        "volume-up": "speaker.wave.3",
        "volume-mute": "speaker.slash",
        "previous": "backward.end",
        "play-pause": "playpause",
        "next": "forward.end",
        "play": "play",
        "pause": "pause",
        "music-note": "music.note",
        "microphone": "mic",
        "headphones": "headphones",
        "battery": "battery.75",
        "battery-charging": "battery.100.bolt",
        "bolt": "bolt",
        "airpod-left": "airpod.left",
        "airpod-right": "airpod.right",
        "airpods-case": "airpodspro",
        "mouse": "computermouse",
        "clock": "clock",
        "timer": "timer",
        "calendar": "calendar",
        "network-up": "arrow.up.right",
        "network-down": "arrow.down.right",
        "currency": "dollarsign.circle",
    ]

    /// General and weather icons are supplied by the icon catalog.
    static var loader: (String) -> NSImage? = { name in
        if let symbol = systemSymbols[name] {
            return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        return NSImage(named: "Icons/" + name)
    }

    /// Template image (drawn in the control's text colour) or nil for an unknown name or a missing asset.
    static func image(named name: String) -> NSImage? {
        guard byName[name] != nil, let image = loader(name) else { return nil }
        image.isTemplate = true
        return image
    }

    // MARK: Inline use in attributed titles

    /// A copy of the icon filled with `color`. NSTextAttachment images are not tinted by the text
    /// colour, so the template has to be baked into the colour the text uses.
    static func tinted(_ image: NSImage, color: NSColor) -> NSImage {
        let result = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        result.isTemplate = false
        return result
    }

    /// The icon as a single attachment character sized to `font` and centred on its cap height,
    /// or nil while the asset is missing.
    static func inlineIcon(_ name: String, color: NSColor, font: NSFont) -> NSAttributedString? {
        guard let image = image(named: name) else { return nil }
        let side = (font.pointSize * 1.1).rounded()
        let attachment = NSTextAttachment()
        attachment.image = tinted(image, color: color)
        attachment.bounds = CGRect(x: 0, y: ((font.capHeight - side) / 2).rounded(), width: side, height: side)
        return NSAttributedString(attachment: attachment)
    }

    // MARK: Defaults

    /// Icon shown by built-in item types that have no "image" in the preset.
    /// Used by the item itself (via SupportedTypesHolder/widgets) and by the customizer for its preview.
    static let builtInDefaults: [String: String] = [
        "brightnessUp": "brightness-up", "brightnessDown": "brightness-down",
        "illuminationUp": "keyboard-light-up", "illuminationDown": "keyboard-light-down",
        "volumeUp": "volume-up", "volumeDown": "volume-down", "mute": "volume-mute",
        "previous": "previous", "play": "play-pause", "next": "next",
        "sleep": "sleep", "displaySleep": "display-sleep", "delete": "delete",
        "exitTouchbar": "close", "close": "close",
        "dnd": "dnd-off", "darkMode": "dark-mode-off", "nightShift": "night-shift-off", "cpu": "cpu",
        "sidecar": "sidecar-off", "eject": "eject", "bluetoothBattery": "battery", "airpodsBattery": "airpods-case",
        "battery": "battery", "timeButton": "clock", "music": "music-note",
    ]

    /// OpenWeatherMap condition code ("01d", "10n", ...) to icon name.
    static func weatherIcon(openWeatherCode code: String) -> String? {
        let night = code.hasSuffix("n")
        switch code.prefix(2) {
        case "01": return night ? "weather-clear-night" : "weather-clear-day"
        case "02": return "weather-partly-cloudy"
        case "03", "04": return "weather-cloudy"
        case "09": return "weather-drizzle"
        case "10": return "weather-rain"
        case "11": return "weather-thunder"
        case "13": return "weather-snow"
        case "50": return "weather-fog"
        default: return nil
        }
    }

    /// Yandex condition ("partly-cloudy", ...) to icon name. The page gives no day/night flag, so "clear" is the day icon.
    static func weatherIcon(yandexCondition condition: String) -> String? {
        switch condition {
        case "clear", "mostly-clear": return "weather-clear-day"
        case "partly-cloudy": return "weather-partly-cloudy"
        case "overcast", "cloudy": return "weather-cloudy"
        case "light-rain", "drizzle": return "weather-drizzle"
        case "rain", "heavy-rain", "sleet": return "weather-rain"
        case "storm", "thunderstorm-with-rain": return "weather-thunder"
        case "light-snow", "snow": return "weather-snow"
        case "fog": return "weather-fog"
        default: return nil
        }
    }
}

/// The BarPilot control strip and menu bar mark.
enum BarPilotMark {
    static let goggles: NSImage = {
        let image = NSImage(size: NSSize(width: 20, height: 16), flipped: false) { _ in
            NSColor.black.setStroke()
            let lenses = NSBezierPath()
            lenses.lineWidth = 1.6
            lenses.lineJoinStyle = .round
            lenses.lineCapStyle = .round
            lenses.append(NSBezierPath(roundedRect: NSRect(x: 1.5, y: 4, width: 7.5, height: 6), xRadius: 2.5, yRadius: 2.5))
            lenses.append(NSBezierPath(roundedRect: NSRect(x: 11, y: 4, width: 7.5, height: 6), xRadius: 2.5, yRadius: 2.5))
            lenses.move(to: NSPoint(x: 9, y: 7.5))
            lenses.line(to: NSPoint(x: 11, y: 7.5))
            lenses.move(to: NSPoint(x: 3, y: 10))
            lenses.curve(to: NSPoint(x: 17, y: 10), controlPoint1: NSPoint(x: 7, y: 14), controlPoint2: NSPoint(x: 13, y: 14))
            lenses.stroke()
            return true
        }
        image.isTemplate = true
        return image
    }()
}
