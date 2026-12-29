import XCTest

final class BluetoothBatteryTests: XCTestCase {
    private typealias BB = BluetoothBattery
    private let airPods = "D0:3E:07:CD:30:F2"
    private let caseEntry = "DD:CB:78:6B:84:CF"
    private let mouse = "D5:86:7C:AD:15:0A"

    /// Trimmed `system_profiler SPBluetoothDataType -json` fixture (macOS formats levels with U+00A0).
    private func fixture(airPods: [String: String]? = nil, caseEntry: [String: String]? = nil,
                         connectedExtra: [[String: [String: String]]] = [],
                         notConnectedExtra: [[String: [String: String]]] = []) -> Data {
        let mainAirPods = airPods ?? [
            "device_address": self.airPods,
            "device_batteryLevelCase": "53\u{a0}%",
            "device_batteryLevelLeft": "74\u{a0}%",
            "device_batteryLevelRight": "9\u{a0}%",
            "device_minorType": "Headphones",
            "device_vendorID": "0x004C",
        ]
        let second = caseEntry ?? ["device_address": self.caseEntry, "device_batteryLevelCase": "53\u{a0}%"]
        let root: [String: Any] = ["SPBluetoothDataType": [[
            "controller_properties": ["controller_state": "attrib_on"],
            "device_connected": [["Pro 2": mainAirPods], ["Pro 2": second]] + connectedExtra,
            "device_not_connected": [
                ["MX Keys Mini": ["device_address": "DF:AF:1F:16:D5:62", "device_minorType": "Keyboard", "device_vendorID": "0x046D"]],
                ["MX Master 3S": ["device_address": mouse, "device_minorType": "Mouse", "device_vendorID": "0x046D"]],
            ] + notConnectedExtra,
        ]]]
        return try! JSONSerialization.data(withJSONObject: root)
    }

    private let powerSources: [[String: Any]] = [
        ["Type": "InternalBattery", "Name": "InternalBattery-0", "Is Charging": false],
        ["Type": "Accessory Source", "Name": "Pro 2 Case", "Part Identifier": "Case", "Product ID": 8212, "Is Charging": false],
        ["Type": "Accessory Source", "Name": "Pro 2", "Part Identifier": "Left", "Product ID": 8212, "Is Charging": false],
        ["Type": "Accessory Source", "Name": "Pro 2", "Part Identifier": "Right", "Product ID": 8212, "Is Charging": true],
        ["Type": "Accessory Source", "Name": "MX Master 3S", "Product ID": 45108, "Is Charging": true],
    ]

    private func airPodsWithProductID() -> [BB.Device] {
        BB.parse(fixture(airPods: [
            "device_address": airPods, "device_batteryLevelLeft": "74\u{a0}%", "device_batteryLevelRight": "9\u{a0}%",
            "device_batteryLevelCase": "53\u{a0}%", "device_minorType": "Headphones", "device_productID": "0x2014",
        ]))
    }

    func testParseFixturePercentStringsAndMalformedInput() throws {
        let devices = BB.parse(fixture())
        let pods = try XCTUnwrap(devices.first { $0.address == airPods })
        XCTAssertEqual(pods.name, "Pro 2")
        XCTAssertEqual(pods.kind, .headphones)
        XCTAssertTrue(pods.isConnected)
        XCTAssertEqual(pods.levels, [.left: 74, .right: 9, .case_: 53])

        let mx = try XCTUnwrap(devices.first { $0.address == mouse })
        XCTAssertEqual(mx.kind, .mouse)
        XCTAssertFalse(mx.isConnected)
        XCTAssertEqual(devices.count, 4)

        XCTAssertEqual(BB.percent("74\u{a0}%"), 74)
        XCTAssertEqual(BB.percent("100%"), 100)
        XCTAssertEqual(BB.percent("5 %"), 5)
        XCTAssertNil(BB.percent(""))
        XCTAssertNil(BB.percent("n/a"))

        XCTAssertTrue(BB.parse(Data("x".utf8)).isEmpty)
        XCTAssertTrue(BB.parse(Data("{}".utf8)).isEmpty)
    }

    func testReadingsFallbackOrderAndDisconnectedFiltering() {
        // Full AirPods readings keep requested order; omitted bud is excluded.
        let all = BB.readings(address: airPods, parts: [.left, .right, .case_], in: BB.parse(fixture()))
        XCTAssertEqual(all.map(\.part), [.left, .right, .case_])
        XCTAssertEqual(all.map(\.level), [74, 9, 53])

        let oneBud = BB.readings(address: airPods, parts: [.left, .right, .case_], in: BB.parse(fixture(airPods: [
            "device_address": airPods, "device_batteryLevelRight": "9\u{a0}%", "device_minorType": "Headphones",
        ])))
        XCTAssertEqual(oneBud.map(\.part), [.right, .case_])

        // Parts reported on a sibling entry with the same name (even with a rotated address) are merged.
        let split = BB.parse(fixture(
            airPods: ["device_address": airPods, "device_batteryLevelLeft": "65\u{a0}%", "device_minorType": "Headphones"],
            caseEntry: ["device_address": "FD:96:8E:6C:38:94", "device_batteryLevelCase": "34\u{a0}%", "device_batteryLevelRight": "61\u{a0}%"]
        ))
        XCTAssertEqual(BB.readings(address: airPods, parts: [.left, .right, .case_], in: split).map(\.level), [65, 61, 34])

        // Disconnected devices return nil; single-battery and generic battery keys map to .main.
        let extra = BB.parse(fixture(
            connectedExtra: [
                ["MX Master 3S": ["device_address": mouse, "device_minorType": "Mouse", "device_batteryLevelMain": "61\u{a0}%"]],
                ["Keys": ["device_address": "CC:DD", "device_minorType": "Keyboard", "device_batteryLevel": "42\u{a0}%"]],
            ],
            notConnectedExtra: [
                ["Magic Mouse": ["device_address": "AA:BB", "device_minorType": "Mouse", "device_batteryLevelMain": "80\u{a0}%"]],
            ]
        ))
        XCTAssertNil(BB.level(address: "AA:BB", part: .main, in: extra))
        XCTAssertEqual(BB.level(address: mouse, part: .main, in: extra), 61)
        XCTAssertEqual(BB.level(address: "CC:DD", part: .main, in: extra), 42)
    }

    func testPickerDevicesSeparateAirPodsFromOtherAccessories() {
        let devices = BB.parse(fixture(notConnectedExtra: [
            ["Beats Solo": ["device_address": "EE:FF", "device_minorType": "Headphones", "device_vendorID": "0x0059"]],
        ]))
        XCTAssertEqual(BB.pickerDevices(devices, airPods: true).map(\.address), [airPods])
        XCTAssertEqual(BB.pickerDevices(devices, airPods: false).map(\.address), ["EE:FF", "DF:AF:1F:16:D5:62", mouse])
    }

    func testChargingSourcesMatchingAndCarryOver() {
        let sources = BB.chargingSources(powerSources)
        XCTAssertEqual(sources.count, 4) // InternalBattery excluded
        XCTAssertEqual(sources.filter(\.isCharging).map(\.part), [.right, .main])

        // Product ID match for AirPods parts.
        let mergedPods = BB.merge(airPodsWithProductID(), charging: sources)
        XCTAssertEqual(BB.readings(address: airPods, parts: [.left, .right, .case_], in: mergedPods).map(\.isCharging), [false, true, false])

        // Name fallback when system_profiler omits product ID.
        let mergedMouse = BB.merge(BB.parse(fixture(connectedExtra: [
            ["MX Master 3S": ["device_address": mouse, "device_minorType": "Mouse", "device_batteryLevelMain": "61\u{a0}%"]],
        ])), charging: sources)
        XCTAssertEqual(BB.readings(address: mouse, parts: [.main], in: mergedMouse).map(\.isCharging), [true])

        // Temporarily missing accessory source carries charging state instead of flickering.
        let leftOnly = BB.chargingSources(powerSources.filter { ($0["Part Identifier"] as? String) == "Left" })
        let carried = BB.carryCharging(from: mergedPods, into: BB.merge(airPodsWithProductID(), charging: leftOnly))
        XCTAssertEqual(BB.readings(address: airPods, parts: [.left, .right, .case_], in: carried).map(\.isCharging), [false, true, false])

        // Explicit isCharging=false clears carried state.
        let unplugged = powerSources.map { source -> [String: Any] in
            var copy = source
            copy["Is Charging"] = false
            return copy
        }
        let stopped = BB.carryCharging(from: mergedPods, into: BB.merge(airPodsWithProductID(), charging: BB.chargingSources(unplugged)))
        XCTAssertEqual(BB.readings(address: airPods, parts: [.left, .right, .case_], in: stopped).map(\.isCharging), [false, false, false])
    }

    func testTintThresholds() {
        XCTAssertEqual(BB.tint(level: 80, isCharging: true), .charging)
        XCTAssertEqual(BB.tint(level: 5, isCharging: true), .charging)
        XCTAssertEqual(BB.tint(level: 19, isCharging: false), .low)
        XCTAssertEqual(BB.tint(level: 20, isCharging: false), .normal)
        XCTAssertEqual(BB.tint(level: 90, isCharging: false), .normal)
    }
}
