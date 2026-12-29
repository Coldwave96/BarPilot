//
//  LocalizationTests.swift
//  BarPilotTests
//
//  Guards the bilingual (English / Simplified Chinese) localization across Localizable.strings
//  and LivePreview.strings, ItemCatalog labels, source string literals, and runtime L10n switching.
//

import XCTest

final class LocalizationTests: XCTestCase {
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    private static let appSources = repoRoot.appendingPathComponent("BarPilot")
    private static let localizations = ["en", "zh-Hans"]

    private static func stringsURL(_ localization: String, table: String = "Localizable") -> URL {
        appSources.appendingPathComponent("\(localization).lproj/\(table).strings")
    }

    private static func loadStrings(_ localization: String, table: String = "Localizable") throws -> [String: String] {
        let data = try Data(contentsOf: stringsURL(localization, table: table))
        let plist = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try XCTUnwrap(plist as? [String: String], "\(localization): \(table).strings is not a flat string table")
    }

    private lazy var tables: [String: [String: String]] = {
        var result: [String: [String: String]] = [:]
        for localization in Self.localizations {
            result[localization] = (try? Self.loadStrings(localization)) ?? [:]
        }
        return result
    }()

    // MARK: 1. Strings table integrity

    func testStringsFilesValidConsistentAndMatchingSpecifiers() throws {
        XCTAssertEqual(L10n.supportedLocalizations, Self.localizations)
        let keyPattern = try NSRegularExpression(pattern: #"^\s*"((?:[^"\\]|\\.)*)"\s*="#, options: .anchorsMatchLines)

        for localization in Self.localizations {
            let table = try Self.loadStrings(localization)
            XCTAssertFalse(table.isEmpty, "\(localization): no entries")

            let empty = table.filter { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.keys.sorted()
            XCTAssertEqual(empty, [], "\(localization): empty translations")

            // PropertyListSerialization silently keeps the last duplicate key, so scan raw text.
            let text = try String(contentsOf: Self.stringsURL(localization), encoding: .utf8)
            var seen = Set<String>(), duplicates: [String] = []
            for match in keyPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let key = String(text[Range(match.range(at: 1), in: text)!])
                if !seen.insert(key).inserted { duplicates.append(key) }
            }
            XCTAssertEqual(duplicates, [], "\(localization): duplicate keys")
        }

        let en = tables["en", default: [:]], zh = tables["zh-Hans", default: [:]]
        XCTAssertEqual(Set(en.keys).subtracting(zh.keys).sorted(), [], "Keys missing in zh-Hans.lproj/Localizable.strings")
        XCTAssertEqual(Set(zh.keys).subtracting(en.keys).sorted(), [], "Keys missing in en.lproj/Localizable.strings")

        for (key, english) in en {
            guard let chinese = zh[key] else { continue }
            let source = Self.formatSpecifiers(in: key)
            XCTAssertEqual(Self.formatSpecifiers(in: english), source, "en value of \"\(key)\" changes format arguments")
            XCTAssertEqual(Self.formatSpecifiers(in: chinese), source, "zh-Hans value of \"\(key)\" changes format arguments")
        }
    }

    func testNoOrphanedKeys() throws {
        let used = try Set(Self.scanSourceKeys().map(\.key)).union(Self.catalogKeys()).union(Self.enumKeys())
        let orphans = Set(tables["en", default: [:]].keys).subtracting(used).sorted()
        XCTAssertEqual(orphans, [], "Keys no longer used anywhere; remove them from both Localizable.strings files")
    }

    func testLivePreviewStringsCoverBothLanguagesAndKeepFormatArguments() throws {
        let english = try Self.loadStrings("en", table: "LivePreview")
        let chinese = try Self.loadStrings("zh-Hans", table: "LivePreview")
        let call = try NSRegularExpression(pattern: #"L10n\.preview\("([^"]+)"\)"#)

        var used = Set(PreviewControlStrip.allCases.map(\.rawValue))
        used.formUnion(PreviewZoom.allCases.compactMap(\.titleKey))
        for (_, text) in try Self.swiftSources() {
            for match in call.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let key = Range(match.range(at: 1), in: text) { used.insert(String(text[key])) }
            }
        }
        XCTAssertEqual(Set(english.keys), used)
        XCTAssertEqual(Set(chinese.keys), used)

        for key in used {
            XCTAssertEqual(english[key], key)
            let translation = try XCTUnwrap(chinese[key])
            XCTAssertFalse(translation.isEmpty, key)
            XCTAssertEqual(Self.formatSpecifiers(in: translation), Self.formatSpecifiers(in: key), key)
        }
    }

    // MARK: 2. Catalog & enum keys

    func testCatalogAndEnumTextLocalizedInBothLanguages() {
        assertLocalized(Self.catalogKeys(), what: "ItemCatalog text")
        assertLocalized(Self.enumKeys(), what: "enum label")
    }

    private static func catalogKeys() -> Set<String> {
        var keys = Set(ItemCategory.allCases.map(\.rawValue))
        func add(_ fields: [FieldSpec]) {
            for field in fields {
                keys.insert(field.label)
                if let help = field.help { keys.insert(help) }
                switch field.kind {
                case let .number(_, unit): if let unit = unit { keys.insert(unit) }
                case let .choice(options): options.forEach { keys.insert("option." + $0) }
                default: break
                }
            }
        }
        for info in ItemCatalog.all {
            keys.insert(info.displayName)
            keys.insert(info.summary)
            add(info.fields)
        }
        for action in ItemCatalog.actionTypes {
            keys.insert(action.displayName)
            add(action.fields)
        }
        ItemCatalog.actionTriggers.forEach { keys.insert(ItemCatalog.triggerTitleKey($0)) }
        return keys
    }

    private static func enumKeys() -> Set<String> {
        var keys = Set(AppLanguage.allCases.map(\.titleKey))
        keys.formUnion(PresetAlign.allCases.map(\.titleKey))
        keys.formUnion(IconCategory.allCases.map(\.rawValue))
        return keys
    }

    // MARK: 3. Localized literals in app sources

    func testSourceLiteralsAreLocalizedInBothLanguages() throws {
        let found = try Self.scanSourceKeys()
        XCTAssertFalse(found.isEmpty, "The source scan found no localized literals; is the path right?")
        for localization in Self.localizations {
            let table = tables[localization, default: [:]]
            let missing = found.filter { table[$0.key] == nil }.map { "\($0.location): \"\($0.key)\"" }
            XCTAssertEqual(missing, [], "Missing in \(localization).lproj/Localizable.strings")
        }
    }

    func testNSLocalizedStringUsesSwitchableBundle() throws {
        let call = try NSRegularExpression(pattern: #"NSLocalizedString\("#)
        let good = try NSRegularExpression(pattern: #"NSLocalizedString\(\s*"(?:[^"\\\n]|\\.)*"\s*,\s*bundle:\s*L10n\.bundle\s*,\s*comment:"#)
        var offenders: [String] = []
        for (file, text) in try Self.swiftSources() {
            let range = NSRange(text.startIndex..., in: text)
            let goodStarts = Set(good.matches(in: text, range: range).map(\.range.location))
            for match in call.matches(in: text, range: range) where !goodStarts.contains(match.range.location) {
                offenders.append("\(file):\(Self.line(of: match.range.location, in: text))")
            }
        }
        XCTAssertEqual(offenders, [], "Use NSLocalizedString(\"English key\", bundle: L10n.bundle, comment: \"…\")")
    }

    func testNoInterpolatedSwiftUILiterals() throws {
        let interpolated = try Self.scanSourceLiterals().filter { literal in
            literal.raw.contains("\\(") && !literal.raw.isPureInterpolation
        }
        XCTAssertEqual(interpolated.map { "\($0.location): \($0.raw)" }, [], "Interpolated localized literals")
    }

    // MARK: 4. Runtime language resolution & switching

    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "BarPilotLocalizationTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        L10n.configure()
        super.tearDown()
    }

    private var sourceResources: Bundle { Bundle(path: Self.appSources.path)! }

    func testLanguageParsingAndResolution() {
        XCTAssertEqual(AppLanguage(storedValue: nil), .system)
        XCTAssertEqual(AppLanguage(storedValue: "garbage"), .system)
        XCTAssertEqual(AppLanguage(storedValue: "system"), .system)
        XCTAssertEqual(AppLanguage(storedValue: "en"), .english)
        XCTAssertEqual(AppLanguage(storedValue: "zh-Hans"), .simplifiedChinese)
        XCTAssertNil(AppLanguage.system.forcedLocalization)

        // Forced language overrides system order.
        XCTAssertEqual(L10n.resolveLocalization(for: .english, systemLanguages: ["zh-Hans-CN"]), "en")
        XCTAssertEqual(L10n.resolveLocalization(for: .simplifiedChinese, systemLanguages: ["en-US"]), "zh-Hans")
        XCTAssertEqual(L10n.resolveLocalization(for: .simplifiedChinese, systemLanguages: []), "zh-Hans")

        // System resolution & fallbacks.
        XCTAssertEqual(L10n.resolveLocalization(for: .system, systemLanguages: ["zh-Hans-CN", "en-CN"]), "zh-Hans")
        XCTAssertEqual(L10n.resolveLocalization(for: .system, systemLanguages: ["zh-CN"]), "zh-Hans")
        XCTAssertEqual(L10n.resolveLocalization(for: .system, systemLanguages: ["fr-FR", "zh-Hans-CN"]), "zh-Hans")
        XCTAssertEqual(L10n.resolveLocalization(for: .system, systemLanguages: ["ja-JP", "de-DE"]), "en")
        XCTAssertEqual(L10n.resolveLocalization(for: .system, systemLanguages: []), "en")
        XCTAssertEqual(L10n.resolveLocalization(for: .simplifiedChinese, systemLanguages: ["en"], available: ["en"]), "en")
    }

    func testLanguagePersistenceSwitchingAndNotification() throws {
        let zhSave = try XCTUnwrap(tables["zh-Hans"]?["Save"])
        L10n.configure(defaults: defaults, resources: sourceResources, systemLanguages: ["en-US"])
        XCTAssertEqual(L10n.language, .system)
        XCTAssertEqual(L10n.tr("Save"), "Save")

        let posted = expectation(forNotification: L10n.languageDidChange, object: nil)
        L10n.setLanguage(.simplifiedChinese)
        wait(for: [posted], timeout: 1)

        XCTAssertEqual(defaults.string(forKey: L10n.languageDefaultsKey), "zh-Hans")
        XCTAssertEqual(ownValue(L10n.appleLanguagesKey) as? [String], ["zh-Hans"])
        XCTAssertEqual(L10n.localization, "zh-Hans")
        XCTAssertEqual(L10n.locale.identifier, "zh-Hans")
        XCTAssertEqual(L10n.tr("Save"), zhSave)
        XCTAssertEqual(NSLocalizedString("Save", bundle: L10n.bundle, comment: ""), zhSave)
        XCTAssertEqual(L10n.option("dynamic"), tables["zh-Hans"]?["option.dynamic"])
        XCTAssertEqual(PresetAlign.left.title, tables["zh-Hans"]?["Left"])
        XCTAssertEqual(ItemCatalog.localizedTriggerTitle("doubleTap"), tables["zh-Hans"]?["Double Tap"])

        // Switching back to system removes the AppleLanguages override.
        L10n.setLanguage(.system)
        XCTAssertEqual(defaults.string(forKey: L10n.languageDefaultsKey), "system")
        XCTAssertNil(ownValue(L10n.appleLanguagesKey))
        XCTAssertEqual(L10n.localization, "en")
        XCTAssertEqual(L10n.tr("Save"), "Save")
    }

    func testStoredLanguageSystemModeAndFallbacks() {
        defaults.set("zh-Hans", forKey: L10n.languageDefaultsKey)
        L10n.configure(defaults: defaults, resources: sourceResources, systemLanguages: ["en-US"])
        XCTAssertEqual(L10n.language, .simplifiedChinese)
        XCTAssertEqual(L10n.tr("No such key 4711"), "No such key 4711")
        XCTAssertEqual(L10n.option("handWritten"), "handWritten")

        // System mode follows system language order.
        defaults.removeObject(forKey: L10n.languageDefaultsKey)
        L10n.configure(defaults: defaults, resources: sourceResources, systemLanguages: ["zh-Hans-CN"])
        XCTAssertEqual(L10n.language, .system)
        XCTAssertEqual(L10n.tr("Quit"), tables["zh-Hans"]?["Quit"])

        // Bundle without lproj folders falls back to English keys.
        L10n.configure(defaults: defaults, resources: Bundle(for: LocalizationTests.self), systemLanguages: ["zh-Hans-CN"])
        XCTAssertEqual(L10n.tr("Save"), "Save")
    }

    private func ownValue(_ key: String) -> Any? {
        defaults.persistentDomain(forName: suiteName)?[key]
    }

    // MARK: Helpers

    private func assertLocalized(_ keys: Set<String>, what: String, file: StaticString = #filePath, line: UInt = #line) {
        for localization in Self.localizations {
            let table = tables[localization, default: [:]]
            let missing = keys.filter { table[$0] == nil }.sorted()
            XCTAssertEqual(missing, [], "\(what) missing in \(localization).lproj/Localizable.strings", file: file, line: line)
        }
    }

    private struct SourceLiteral {
        let raw: String
        let location: String
        var key: String { raw.unescapedSwiftLiteral }
    }

    private static let literalPattern: NSRegularExpression = {
        let initializers = ["Text", "Button", "Label", "Toggle", "Picker", "Menu", "TextField", "SecureField",
                            "ColorPicker", "Section", "Link", "GroupBox", "DisclosureGroup", "LabeledContent"]
        let modifiers = ["help", "accessibilityLabel", "accessibilityHint", "accessibilityValue", "navigationTitle",
                         "confirmationDialog", "alert"]
        let callees = ["NSLocalizedString", #"L10n\.tr"#]
            + initializers.map { #"(?<![\w.])"# + $0 }
            + modifiers.map { #"\."# + $0 }
        let pattern = "(?:" + callees.joined(separator: "|") + #")\(\s*"((?:[^"\\\n]|\\.)*)""#
        return try! NSRegularExpression(pattern: pattern)
    }()

    private static func swiftSources() throws -> [(String, String)] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: appSources, includingPropertiesForKeys: nil))
        var result: [(String, String)] = []
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            let code = text.components(separatedBy: "\n").map {
                $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") ? "" : $0
            }.joined(separator: "\n")
            result.append((url.path.replacingOccurrences(of: repoRoot.path + "/", with: ""), code))
        }
        return result.sorted { $0.0 < $1.0 }
    }

    private static func scanSourceLiterals() throws -> [SourceLiteral] {
        var result: [SourceLiteral] = []
        for (file, text) in try swiftSources() {
            for match in literalPattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                let raw = String(text[Range(match.range(at: 1), in: text)!])
                result.append(SourceLiteral(raw: raw, location: "\(file):\(line(of: match.range.location, in: text))"))
            }
        }
        return result
    }

    private static func scanSourceKeys() throws -> [SourceLiteral] {
        try scanSourceLiterals().filter { !$0.raw.isEmpty && !$0.raw.isPureInterpolation }
    }

    private static func line(of utf16Offset: Int, in text: String) -> Int {
        let prefix = (text as NSString).substring(to: utf16Offset)
        return prefix.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
    }

    private static func formatSpecifiers(in text: String) -> [String] {
        let pattern = try! NSRegularExpression(pattern: #"%(?:(\d+)\$)?[-+ #0]*\d*(?:\.\d+)?(hh|h|ll|l|q|z|t|j|L)?([@dDiuUxXoOfeEgGcCsSpaA%])"#)
        var result: [String] = []
        var index = 0
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let conversion = String(text[Range(match.range(at: 3), in: text)!])
            if conversion == "%" { continue }
            index += 1
            let position = Range(match.range(at: 1), in: text).map { Int(text[$0])! } ?? index
            let length = Range(match.range(at: 2), in: text).map { String(text[$0]) } ?? ""
            result.append("\(position):\(length)\(conversion)")
        }
        return result.sorted()
    }
}

private extension String {
    var isPureInterpolation: Bool {
        guard contains("\\(") else { return false }
        let words = replacingOccurrences(of: #"\\\([^()]*(\([^()]*\))?[^()]*\)"#,
                                         with: "", options: .regularExpression)
        return words.unicodeScalars.allSatisfy {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.punctuationCharacters.contains($0)
        }
    }

    var unescapedSwiftLiteral: String {
        var result = ""
        var iterator = makeIterator()
        while let character = iterator.next() {
            guard character == "\\", let escaped = iterator.next() else {
                result.append(character)
                continue
            }
            switch escaped {
            case "n": result.append("\n")
            case "t": result.append("\t")
            case "r": result.append("\r")
            case "0": result.append("\0")
            case "u":
                var hex = ""
                _ = iterator.next() // "{"
                while let h = iterator.next(), h != "}" { hex.append(h) }
                if let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) { result.unicodeScalars.append(scalar) }
            default: result.append(escaped)
            }
        }
        return result
    }
}
