import AppKit
import XCTest

final class IconLibraryTests: XCTestCase {
    // #filePath is BarPilotTests/IconLibraryTests.swift; the repository root is two levels up.
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let iconsDirectory = root.appendingPathComponent("assets/icons")

    private struct ManifestEntry: Decodable {
        let name: String
        let title: String
        let category: String
        let systemSymbol: String?
    }

    private func manifest() throws -> [ManifestEntry] {
        try JSONDecoder().decode([ManifestEntry].self, from: Data(contentsOf: Self.iconsDirectory.appendingPathComponent("manifest.json")))
    }

    private func svgExists(_ name: String) -> Bool {
        FileManager.default.fileExists(atPath: Self.iconsDirectory.appendingPathComponent(name + ".svg").path)
    }

    /// Mirrors production loading without requiring an app bundle: SF Symbols load natively, while
    /// custom outline icons load from assets/icons/*.svg. Images are cached so identity checks work.
    private var cache: [String: NSImage] = [:]
    private var savedLoader: ((String) -> NSImage?)!

    override func setUp() {
        savedLoader = IconLibrary.loader
        IconLibrary.loader = { [unowned self] name in
            if let hit = self.cache[name] { return hit }
            let image: NSImage?
            if let symbol = IconLibrary.systemSymbols[name] {
                image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            } else {
                image = NSImage(contentsOf: Self.iconsDirectory.appendingPathComponent(name + ".svg"))
            }
            if let image { self.cache[name] = image }
            return image
        }
    }

    override func tearDown() {
        IconLibrary.loader = savedLoader
    }

    // MARK: Manifest & symbols

    func testManifestMatchesSwiftListAndOnlyCustomSVGsExist() throws {
        let entries = try manifest()
        XCTAssertEqual(IconLibrary.all.map(\.name), entries.map(\.name))
        XCTAssertEqual(IconLibrary.all.map(\.title), entries.map(\.title))
        XCTAssertEqual(IconLibrary.all.map(\.category.rawValue), entries.map(\.category))
        XCTAssertEqual(Set(IconLibrary.all.map(\.name)).count, IconLibrary.all.count, "duplicate icon names")

        let manifestSymbols = Dictionary(uniqueKeysWithValues: entries.compactMap { entry in
            entry.systemSymbol.map { (entry.name, $0) }
        })
        XCTAssertEqual(manifestSymbols, IconLibrary.systemSymbols, "manifest systemSymbol entries must match IconLibrary.systemSymbols")

        let missingCustomSVGs = entries.filter { $0.systemSymbol == nil }.map(\.name).filter { !svgExists($0) }
        XCTAssertTrue(missingCustomSVGs.isEmpty, "missing custom SVGs: \(missingCustomSVGs.joined(separator: ", "))")

        let shadowedSVGs = entries.filter { $0.systemSymbol != nil }.map(\.name).filter { svgExists($0) }
        XCTAssertTrue(shadowedSVGs.isEmpty, "redundant SVGs shadowed by SF Symbols: \(shadowedSVGs.joined(separator: ", "))")
    }

    func testBuiltInDefaultsWidgetIconsAndSystemSymbols() throws {
        for (type, icon) in IconLibrary.builtInDefaults {
            XCTAssertNotNil(IconLibrary.info(for: icon), "default icon \(icon) of \(type) is not in the manifest")
            XCTAssertNotNil(ItemCatalog.info(for: type), "\(type) is not a customizer item type")
            XCTAssertNotNil(IconLibrary.systemSymbols[icon], "Missing SF Symbol mapping for \(type) (\(icon))")
        }

        // Names used directly by widgets.
        for icon in ["bolt", "hourglass", "dnd-on", "dnd-off", "dark-mode-on", "dark-mode-off", "night-shift-on",
                     "night-shift-off", "sidecar-on", "sidecar-off", "eject", "eject-done",
                     "airpod-left", "airpod-right", "airpods-case", "mouse", "keyboard", "headphones"] {
            XCTAssertNotNil(IconLibrary.info(for: icon), icon)
        }
        XCTAssertNotEqual(IconLibrary.systemSymbols["sidecar-on"], IconLibrary.systemSymbols["sidecar-off"])

        for (name, symbol) in IconLibrary.systemSymbols {
            let image = try XCTUnwrap(
                NSImage(systemSymbolName: symbol, accessibilityDescription: nil),
                "Missing SF Symbol \(symbol) for \(name)"
            )
            XCTAssertGreaterThan(image.size.width, 0, "\(symbol) width must be > 0")
            XCTAssertGreaterThan(image.size.height, 0, "\(symbol) height must be > 0")
            XCTAssertLessThanOrEqual(image.size.width, 30.0, "\(symbol) exceeds Touch Bar height and may clip")
            XCTAssertLessThanOrEqual(image.size.height, 30.0, "\(symbol) exceeds Touch Bar height and may clip")
        }
    }

    func testWeatherMappingsReferenceManifestIcons() {
        for code in ["01d", "01n", "02d", "02n", "03d", "04n", "09d", "10n", "11d", "13n", "50d"] {
            guard let name = IconLibrary.weatherIcon(openWeatherCode: code) else { return XCTFail(code) }
            XCTAssertNotNil(IconLibrary.info(for: name), name)
        }
        XCTAssertEqual(IconLibrary.weatherIcon(openWeatherCode: "01n"), "weather-clear-night")
        XCTAssertNil(IconLibrary.weatherIcon(openWeatherCode: "99d"))

        for wmo in [0, 1, 2, 3, 45, 48, 51, 55, 61, 65, 71, 75, 80, 82, 85, 95, 99] {
            guard let name = IconLibrary.weatherIcon(wmoCode: wmo, isDay: true) else { return XCTFail("WMO \(wmo)") }
            XCTAssertNotNil(IconLibrary.info(for: name), name)
        }
        XCTAssertEqual(IconLibrary.weatherIcon(wmoCode: 0, isDay: true), "weather-clear-day")
        XCTAssertEqual(IconLibrary.weatherIcon(wmoCode: 0, isDay: false), "weather-clear-night")
        XCTAssertNil(IconLibrary.weatherIcon(wmoCode: 999))
    }

    // MARK: Loading & JSON decoding

    func testImageLoadingAndInlineIcon() throws {
        // Both SF-Symbol-backed and custom-SVG icons resolve as template images.
        for name in ["brightness-up", "globe"] {
            let image = IconLibrary.image(named: name)
            XCTAssertNotNil(image, name)
            XCTAssertEqual(image?.isTemplate, true, name)
        }
        XCTAssertNil(IconLibrary.image(named: "no-such-icon"))
        XCTAssertNil(IconLibrary.image(named: "../globe"), "only manifest names are accepted")

        let font = NSFont.systemFont(ofSize: 15)
        let inline = try XCTUnwrap(IconLibrary.inlineIcon("globe", color: .red, font: font))
        let attachment = try XCTUnwrap(inline.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
        XCTAssertEqual(attachment.image?.isTemplate, false, "the attachment image carries its colour")
        XCTAssertGreaterThan(attachment.bounds.width, 0)
        XCTAssertNil(IconLibrary.inlineIcon("no-such-icon", color: .white, font: font))
    }

    private func decode(_ json: String) throws -> BarItemDefinition {
        try JSONDecoder().decode([BarItemDefinition].self, from: Data(("[" + json + "]").utf8))[0]
    }

    private func image(of definition: BarItemDefinition) -> NSImage? {
        if case let .image(source)? = definition.additionalParameters[.image] { return source.image }
        return nil
    }

    private func titleOf(_ definition: BarItemDefinition) -> String? {
        if case let .staticButton(title) = definition.type { return title }
        return nil
    }

    func testImageJSONDecodingOverridesAndFallbacks() throws {
        let named = try decode(#"{"type":"staticButton","title":"x","image":{"icon":"globe"}}"#)
        XCTAssertTrue(image(of: named) === cache["globe"])
        XCTAssertEqual(image(of: named)?.isTemplate, true)

        let unknown = try decode(#"{"type":"staticButton","title":"x","image":{"icon":"nope"}}"#)
        guard case .image? = unknown.additionalParameters[.image] else { return XCTFail("image parameter missing") }
        XCTAssertNil(image(of: unknown))

        // 1x1 transparent PNG
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
        let embedded = try decode(#"{"type":"staticButton","title":"x","image":{"base64":"\#(png)"}}"#)
        XCTAssertNotNil(image(of: embedded))
        let missingPath = try decode(#"{"type":"staticButton","title":"x","image":{"filePath":"/no/such/file.png"}}"#)
        XCTAssertNil(image(of: missingPath))

        let plain = try decode(#"{"type":"volumeUp"}"#)
        XCTAssertTrue(image(of: plain) === cache["volume-up"], "built-in default icon")
        let overridden = try decode(#"{"type":"volumeUp","image":{"icon":"globe"}}"#)
        XCTAssertTrue(image(of: overridden) === cache["globe"], "an \"image\" in the preset replaces the default icon")

        // Fallback to text title when default icon loader returns nil.
        let diskLoader = IconLibrary.loader
        IconLibrary.loader = { _ in nil }
        XCTAssertEqual(try titleOf(decode(#"{"type":"sleep"}"#)), "☕️")
        XCTAssertEqual(try titleOf(decode(#"{"type":"delete"}"#)), "del")
        IconLibrary.loader = diskLoader
        let withIcon = try decode(#"{"type":"delete"}"#)
        XCTAssertEqual(titleOf(withIcon), "")
    }

    /// Fails when an SVG or manifest entry changed without re-running build-assets.py.
    func testCommittedCatalogIsUpToDate() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["python3", "-I", Self.iconsDirectory.appendingPathComponent("build-assets.py").path, "--check"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { throw XCTSkip("python3 is not available: \(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, "run `python3 -I assets/icons/build-assets.py`:\n" + String(decoding: data, as: UTF8.self))
    }
}
