import AppKit
import XCTest

final class ParseConfigTests: XCTestCase {
    private func decode(_ json: String) throws -> [BarItemDefinition] {
        try JSONDecoder().decode([BarItemDefinition].self, from: Data(json.utf8))
    }

    func testStaticButtonActionsAndPredefinedEscape() throws {
        let items = try decode("""
        [
          { "type": "staticButton", "title": "Plain" },
          { "type": "staticButton", "title": "Modern", "actions": [ { "trigger": "singleTap", "action": "hidKey", "keycode": 123 } ] },
          { "type": "staticButton", "title": "Legacy", "action": "hidKey", "keycode": 123 },
          {
            "type": "staticButton",
            "title": "",
            "image": { "systemName": "bubble.left.and.bubble.right" },
            "action": "keyCombo",
            "keycode": 45,
            "modifiers": ["command", "option"],
            "longAction": "keyCombo",
            "longKeycode": 46,
            "longModifiers": ["shift"]
          },
          { "type": "escape", "width": 110 }
        ]
        """)
        XCTAssertEqual(items.count, 5)

        guard case .staticButton("Plain") = items[0].type else { return XCTFail("Expected plain staticButton") }
        XCTAssertTrue(items[0].actions.isEmpty)

        guard case .hidKey(keycode: 123)? = items[1].actions.first(where: { $0.trigger == .singleTap })?.value else {
            return XCTFail("Expected modern hidKey action")
        }
        guard case .hidKey(keycode: 123) = items[2].legacyAction else {
            return XCTFail("Expected legacy hidKey action")
        }

        guard case let .keyCombo(keycode, modifiers) = items[3].legacyAction else {
            return XCTFail("Expected legacy keyCombo action")
        }
        XCTAssertEqual(keycode, 45)
        XCTAssertEqual(modifiers, ["command", "option"])
        guard case let .keyCombo(longKeycode, longModifiers) = items[3].legacyLongAction else {
            return XCTFail("Expected legacy long keyCombo action")
        }
        XCTAssertEqual(longKeycode, 46)
        XCTAssertEqual(longModifiers, ["shift"])
        guard case let .image(source)? = items[3].additionalParameters[.image] else {
            return XCTFail("Expected SF Symbol image source")
        }
        XCTAssertNotNil(source.image)

        guard case .staticButton("esc") = items[4].type,
              case .keyPress(keycode: 53)? = items[4].actions.first(where: { $0.trigger == .singleTap })?.value,
              case .width(110)? = items[4].additionalParameters[.width]
        else {
            return XCTFail("Expected predefined escape with width 110")
        }
    }

    func testAppleScriptSourceAndRefreshInterval() throws {
        let items = try decode("""
        [
          { "type": "appleScriptTitledButton", "source": { "inline": "tell everything fine" }, "refreshInterval": 305 },
          { "type": "appleScriptTitledButton", "source": { "filePath": "/ololo/pew" } },
          { "type": "appleScriptTitledButton", "source": { "filePath": "~/pew" } }
        ]
        """)

        guard case let .appleScriptTitledButton(inlineSource, interval, _) = items[0].type else {
            return XCTFail("Expected inline appleScriptTitledButton")
        }
        XCTAssertEqual(inlineSource.string, "tell everything fine")
        XCTAssertEqual(interval, 305)

        guard case let .appleScriptTitledButton(absSource, _, _) = items[1].type else {
            return XCTFail("Expected filePath appleScriptTitledButton")
        }
        XCTAssertEqual((absSource as? Source)?.filePath, "/ololo/pew")

        guard case let .appleScriptTitledButton(tildeSource, _, _) = items[2].type else {
            return XCTFail("Expected tilde filePath appleScriptTitledButton")
        }
        let expandedURL = URL(fileURLWithPath: NSString("~/pew").expandingTildeInPath)
        XCTAssertEqual((tildeSource as? Source)?.filePath?.fileURL, expandedURL)
    }

    func testBackgroundHexColor() throws {
        let items = try decode("""
        [
          { "type": "staticButton", "title": "Opaque", "background": "#FF0000" },
          { "type": "staticButton", "title": "Alpha", "background": "#FF000080" },
          { "type": "staticButton", "title": "Invalid", "background": "#ZZZZZZ" }
        ]
        """)

        guard case let .background(opaque)? = items[0].additionalParameters[.background] else {
            return XCTFail("Expected opaque background color")
        }
        XCTAssertEqual(opaque.redComponent, 1.0, accuracy: 0.01)
        XCTAssertEqual(opaque.greenComponent, 0.0, accuracy: 0.01)
        XCTAssertEqual(opaque.blueComponent, 0.0, accuracy: 0.01)
        XCTAssertEqual(opaque.alphaComponent, 1.0, accuracy: 0.01)

        guard case let .background(translucent)? = items[1].additionalParameters[.background] else {
            return XCTFail("Expected translucent background color")
        }
        XCTAssertEqual(translucent.alphaComponent, 0.5, accuracy: 0.01)

        XCTAssertNil(items[2].additionalParameters[.background])
        XCTAssertNil("#12345".hexColor)
    }

    func testWidgetSpecificDecoding() throws {
        let items = try decode("""
        [
          { "type": "weather" },
          { "type": "yandexWeather", "refreshInterval": 900 },
          { "type": "keyboardBrightness" },
          { "type": "keyboardBrightness", "refreshInterval": 2 },
          { "type": "sidecar" },
          { "type": "sidecar", "deviceName": "Studio iPad" },
          { "type": "eject" },
          { "type": "eject", "volumes": ["T7", "XcodeData"] },
          { "type": "bluetoothBattery", "device": "AA" },
          { "type": "airpodsBattery", "device": "BB" },
          { "type": "group", "items": [] },
          { "type": "group", "style": "icon", "items": [] },
          { "type": "group", "style": "text", "items": [] }
        ]
        """)

        guard case let .weather(_, _, apiKey, _) = items[0].type else { return XCTFail() }
        XCTAssertEqual(apiKey, "")
        // Legacy yandexWeather alias migrates seamlessly to Open-Meteo (empty API key, metric).
        guard case .weather(interval: 900, units: "metric", api_key: "", icon_type: "images") = items[1].type else {
            return XCTFail("Expected legacy yandexWeather alias to decode as Open-Meteo weather")
        }

        guard case .keyboardBrightness(0.5) = items[2].type,
              case .keyboardBrightness(2) = items[3].type else { return XCTFail() }

        guard case .sidecar(nil) = items[4].type,
              case .sidecar("Studio iPad") = items[5].type else { return XCTFail() }

        guard case .eject([]) = items[6].type,
              case .eject(["T7", "XcodeData"]) = items[7].type else { return XCTFail() }

        guard case .bluetoothBattery("AA") = items[8].type,
              case .airpodsBattery("BB") = items[9].type else { return XCTFail() }

        let groupStyles: [Bool] = items[10...12].compactMap {
            if case let .group(_, showsIcon) = $0.type { return showsIcon }
            return nil
        }
        XCTAssertEqual(groupStyles, [false, true, false])
    }

    func testPilotPetAndAIActionDecoding() throws {
        let items = try decode("""
        [
          { "type": "pilotPet" },
          { "type": "pilotPet", "width": 120, "align": "right" },
          {
            "type": "aiAction",
            "title": "翻译",
            "prompt": "Translate to English:",
            "icon": "globe",
            "matchAppId": "com\\\\.microsoft\\\\.VSCode"
          }
        ]
        """)

        guard case .pilotPet = items[0].type, case .pilotPet = items[1].type else { return XCTFail() }
        XCTAssertNil(items[0].additionalParameters[.width])
        guard case .width(120)? = items[1].additionalParameters[.width],
              case .align(.right)? = items[1].additionalParameters[.align] else { return XCTFail() }

        guard case let .aiAction(title, prompt, icon) = items[2].type else { return XCTFail() }
        XCTAssertEqual(title, "翻译")
        XCTAssertEqual(prompt, "Translate to English:")
        XCTAssertEqual(icon, "globe")
        guard case .matchAppId("com\\.microsoft\\.VSCode")? = items[2].additionalParameters[.matchAppId] else {
            return XCTFail()
        }
    }
}
