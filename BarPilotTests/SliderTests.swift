import AppKit
import CoreAudio
import XCTest

final class SliderTests: XCTestCase {
    private final class RecordingSliderItem: SliderTouchBarItem {
        var level: Float?

        override func userDidChangeLevel(_ normalized: Float) {
            level = normalized
        }
    }

    func testSliderDispatchesNormalizedInputAndIgnoresStaleSystemValue() {
        let item = RecordingSliderItem(identifier: .init("test.slider"), usesDynamicKnob: true)
        let slider = item.sliderItem
        item.updateDisplayedLevel(0.4)
        XCTAssertEqual(slider.floatValue, 40)
        XCTAssertNil(item.level)

        XCTAssertTrue(slider.isContinuous)
        slider.floatValue = 25
        XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        XCTAssertEqual(item.level, 0.25)
        item.updateDisplayedLevel(0.4)
        XCTAssertEqual(slider.floatValue, 25, "a polled value must not pull the knob away from the finger")
    }

    func testDynamicKnobSliderPreservesTargetActionAndRange() {
        let item = SliderTouchBarItem(identifier: .init("test.dynamic"), usesDynamicKnob: true)
        let slider = item.sliderItem
        let action = slider.action
        slider.doubleValue = 55

        XCTAssertTrue(slider.cell is CustomSliderCell, "usesDynamicKnob must install CustomSliderCell upfront")
        XCTAssertEqual(slider.minValue, 0)
        XCTAssertEqual(slider.maxValue, 100)

        item.updateDynamicKnob(symbolName: "speaker.wave.2")
        XCTAssertTrue(slider.target === item)
        XCTAssertEqual(slider.action, action)
        XCTAssertEqual(slider.maxValue, 100)
        XCTAssertEqual(slider.doubleValue, 55)
        let knobImage = (slider.cell as? CustomSliderCell)?.knobImage
        XCTAssertNotNil(knobImage)
        XCTAssertEqual(knobImage?.isTemplate, false, "Template knob icons are pre-tinted white for the Touch Bar")

        // Updating knob on a plain CustomSlider also preserves target/action/range.
        let plainItem = SliderTouchBarItem(identifier: .init("test.plain"))
        let plain = plainItem.sliderItem
        plain.doubleValue = 42
        plain.setKnobImage(knobImage)
        XCTAssertTrue(plain.cell is CustomSliderCell)
        XCTAssertTrue(plain.target === plainItem)
        XCTAssertEqual(plain.action, action)
        XCTAssertTrue(plain.isContinuous)
        XCTAssertEqual(plain.maxValue, 100)
        XCTAssertEqual(plain.doubleValue, 42)
    }

    func testDynamicVolumeAndBrightnessSymbols() {
        XCTAssertEqual(DynamicSliderIcon.volumeSymbolName(level: 0.8, muted: true), "speaker.slash")
        XCTAssertEqual(DynamicSliderIcon.volumeSymbolName(level: 0.0, muted: false), "speaker.slash")
        XCTAssertEqual(DynamicSliderIcon.volumeSymbolName(level: 0.2, muted: false), "speaker.wave.1")
        XCTAssertEqual(DynamicSliderIcon.volumeSymbolName(level: 0.5, muted: false), "speaker.wave.2")
        XCTAssertEqual(DynamicSliderIcon.volumeSymbolName(level: 0.9, muted: false), "speaker.wave.3")

        let expectedLow: String
        let expectedMid: String
        let expectedHigh: String
        if #available(macOS 14.0, *) {
            expectedLow = "lightbulb.min"
            expectedMid = "lightbulb.max"
            expectedHigh = "lightbulb.max.fill"
        } else {
            expectedLow = "sun.min"
            expectedMid = "sun.max"
            expectedHigh = "sun.max.fill"
        }
        XCTAssertEqual(DynamicSliderIcon.brightnessSymbolName(level: 0.05), "lightbulb")
        XCTAssertEqual(DynamicSliderIcon.brightnessSymbolName(level: 0.35), expectedLow)
        XCTAssertEqual(DynamicSliderIcon.brightnessSymbolName(level: 0.70), expectedMid)
        XCTAssertEqual(DynamicSliderIcon.brightnessSymbolName(level: 0.95), expectedHigh)

        for name in ["speaker.slash", "speaker.wave.1", "speaker.wave.2", "speaker.wave.3",
                     "lightbulb", expectedLow, expectedMid, expectedHigh] {
            XCTAssertNotNil(DynamicSliderIcon.symbolImage(named: name), "Missing SF Symbol \(name)")
        }
    }

    func testCoreAudioMuteToggleAction() {
        XCTAssertEqual(CoreAudioOutput.nextMuteToggleAction(isMuted: true, volume: 0.5), .unmute(restoreVolume: nil))
        XCTAssertEqual(
            CoreAudioOutput.nextMuteToggleAction(isMuted: true, volume: 0.0),
            .unmute(restoreVolume: CoreAudioOutput.unmuteFallbackVolume)
        )
        XCTAssertEqual(
            CoreAudioOutput.nextMuteToggleAction(isMuted: false, volume: 0.0),
            .unmute(restoreVolume: CoreAudioOutput.unmuteFallbackVolume)
        )
        XCTAssertEqual(CoreAudioOutput.nextMuteToggleAction(isMuted: false, volume: 0.5), .mute)
    }

    func testCoreAudioBluetoothTransportClassification() {
        XCTAssertTrue(CoreAudioOutput.isBluetoothTransport(UInt32(kAudioDeviceTransportTypeBluetooth)))
        XCTAssertTrue(CoreAudioOutput.isBluetoothTransport(UInt32(kAudioDeviceTransportTypeBluetoothLE)))
        XCTAssertFalse(CoreAudioOutput.isBluetoothTransport(UInt32(kAudioDeviceTransportTypeBuiltIn)))
        XCTAssertFalse(CoreAudioOutput.isBluetoothTransport(nil))
    }

    // Items are replaced on every preset reload. These controllers used to retain themselves through a
    // target/selector timer or CoreAudio listener blocks and kept polling forever.

    func testVolumeSliderPreservesWiringAndIsReleased() {
        weak var weakItem: VolumeViewController?
        autoreleasepool {
            let item = VolumeViewController(identifier: NSTouchBarItem.Identifier("test.volume"))
            XCTAssertTrue(item.sliderItem.cell is CustomSliderCell)
            XCTAssertTrue(item.sliderItem.target === item)
            XCTAssertNotNil(item.sliderItem.action)
            XCTAssertEqual(item.sliderItem.maxValue, 100)
            weakItem = item
        }
        XCTAssertNil(weakItem)
    }

    func testKeyboardBrightnessSliderIsReleased() {
        weak var weakItem: KeyboardBrightnessViewController?
        autoreleasepool {
            let item = KeyboardBrightnessViewController(identifier: NSTouchBarItem.Identifier("test.keyboard"), refreshInterval: 0.5)
            weakItem = item
        }
        XCTAssertNil(weakItem)
    }
}
