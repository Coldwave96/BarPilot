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
          { "type": "weather", "refreshInterval": 900, "units": "imperial", "city": "Tokyo" },
          { "type": "weather", "api_key": "legacy", "icon_type": "text" },
          { "type": "currency", "from": "BTC", "to": "USD" },
          { "type": "mute" },
          { "type": "lockScreen" },
          { "type": "screenSaver" },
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

        guard case .weather(interval: 1800, units: nil, city: nil) = items[0].type,
              case .weather(interval: 900, units: "imperial", city: "Tokyo") = items[1].type,
              case .weather(interval: 1800, units: nil, city: nil) = items[2].type else {
            return XCTFail("Expected keyless Open-Meteo weather decoding with optional units/city")
        }
        // Removed upstream currency widget still degrades safely to "unknown" instead of crashing.
        guard case .staticButton("unknown") = items[3].type else {
            return XCTFail("Expected removed currency preset to degrade to unknown button")
        }
        guard case .mute = items[4].type,
              case .lockScreen = items[5].type,
              case .screenSaver = items[6].type else {
            return XCTFail("Expected mute / lockScreen / screenSaver decoding")
        }

        guard case .keyboardBrightness(0.5) = items[7].type,
              case .keyboardBrightness(2) = items[8].type else { return XCTFail() }

        guard case .sidecar(nil) = items[9].type,
              case .sidecar("Studio iPad") = items[10].type else { return XCTFail() }

        guard case .eject([]) = items[11].type,
              case .eject(["T7", "XcodeData"]) = items[12].type else { return XCTFail() }

        guard case .bluetoothBattery("AA") = items[13].type,
              case .airpodsBattery("BB") = items[14].type else { return XCTFail() }

        let groupStyles: [Bool] = items[15...17].compactMap {
            if case let .group(_, showsIcon) = $0.type { return showsIcon }
            return nil
        }
        XCTAssertEqual(groupStyles, [false, true, false])
    }

    func testWeatherParserWMOUnitsAndPayloadDecoding() throws {
        XCTAssertEqual(WeatherParser.effectiveUnit(override: .imperial, preference: .metric), .imperial)
        XCTAssertEqual(WeatherParser.effectiveUnit(override: .metric, preference: .imperial), .metric)
        XCTAssertEqual(WeatherParser.effectiveUnit(override: nil, preference: .imperial), .imperial)
        XCTAssertEqual(WeatherParser.effectiveUnit(override: nil, preference: .metric), .metric)

        let wmoCases: [(Int, Bool, String, WeatherSky)] = [
            (0, true, "sun.max.fill", .sun),
            (0, false, "moon.stars.fill", .night),
            (2, true, "cloud.sun.fill", .clouds),
            (2, false, "cloud.moon.fill", .night),
            (3, true, "cloud.fill", .clouds),
            (45, true, "cloud.fog.fill", .clouds),
            (53, true, "cloud.drizzle.fill", .rain),
            (61, true, "cloud.rain.fill", .rain),
            (75, false, "cloud.snow.fill", .snow),
            (95, true, "cloud.bolt.rain.fill", .rain),
            (999, true, "cloud.sun.fill", .clouds),
        ]
        for (code, isDay, symbol, sky) in wmoCases {
            let payload = #"{"current":{"temperature_2m":21.6,"weather_code":\#(code),"is_day":\#(isDay ? 1 : 0)}}"#
            let forecast = try XCTUnwrap(WeatherParser.parseForecast(from: Data(payload.utf8)))
            XCTAssertEqual(forecast, WeatherForecastReading(temperatureText: "22°", symbolName: symbol, sky: sky), "WMO \(code)")
            XCTAssertNotNil(NSImage(systemSymbolName: symbol, accessibilityDescription: nil), "Missing SF Symbol \(symbol)")
        }

        let geo = WeatherParser.parseGeocodingLocation(from: Data(#"{"results":[{"name":"Tokyo","latitude":35.6895,"longitude":139.6917}]}"#.utf8))
        XCTAssertEqual(geo, WeatherLocation(name: "Tokyo", latitude: 35.6895, longitude: 139.6917))
        XCTAssertNil(WeatherParser.parseGeocodingLocation(from: Data(#"{"results":[{"name":"Bad","latitude":95.0,"longitude":0.0}]}"#.utf8)))

        let geoJS = WeatherParser.parseGeoJSLocation(from: Data(#"{"city":"Shanghai","latitude":"31.2304","longitude":"121.4737"}"#.utf8))
        XCTAssertEqual(geoJS, WeatherLocation(name: "Shanghai", latitude: 31.2304, longitude: 121.4737))

        let ipWho = WeatherParser.parseIPWhoIsLocation(from: Data(#"{"success":true,"city":"Osaka","latitude":34.6937,"longitude":135.5023}"#.utf8))
        XCTAssertEqual(ipWho, WeatherLocation(name: "Osaka", latitude: 34.6937, longitude: 135.5023))
        XCTAssertNil(WeatherParser.parseIPWhoIsLocation(from: Data(#"{"success":false,"city":"Osaka","latitude":34.6937,"longitude":135.5023}"#.utf8)))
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
