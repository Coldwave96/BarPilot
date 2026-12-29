//
//  KeyboardBrightnessViewController.swift
//  BarPilot
//
//  Slider for the keyboard backlight.
//

import AppKit
import ObjectiveC

/// Keyboard backlight level through CoreBrightness' private `KeyboardBrightnessClient`.
///
/// Everything is resolved at runtime, so a macOS without these selectors leaves the slider disabled
/// instead of crashing.
final class KeyboardBacklight {
    static let shared = KeyboardBacklight()

    private typealias GetFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetFn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

    private let client: NSObject?
    private let keyboardID: UInt64?
    private let getSel = NSSelectorFromString("brightnessForKeyboard:")
    private let setSel = NSSelectorFromString("setBrightness:forKeyboard:")
    private let getImp: GetFn?
    private let setImp: SetFn?

    private init() {
        _ = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY)
        let copyIDsSel = NSSelectorFromString("copyKeyboardBacklightIDs")
        guard let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type,
              class_getInstanceMethod(cls, copyIDsSel) != nil,
              class_getInstanceMethod(cls, getSel) != nil,
              class_getInstanceMethod(cls, setSel) != nil
        else {
            client = nil; keyboardID = nil; getImp = nil; setImp = nil
            NSLog("BarPilot: KeyboardBrightnessClient is not available, keyboard brightness slider disabled")
            return
        }
        let client = cls.init()
        self.client = client
        let ids = client.perform(copyIDsSel)?.takeRetainedValue() as? [NSNumber]
        keyboardID = ids?.first?.uint64Value
        getImp = unsafeBitCast(class_getMethodImplementation(cls, getSel), to: GetFn.self)
        setImp = unsafeBitCast(class_getMethodImplementation(cls, setSel), to: SetFn.self)
    }

    var isAvailable: Bool { client != nil && keyboardID != nil }

    /// 0...1, or nil when unavailable.
    var level: Float? {
        guard let client, let id = keyboardID, let get = getImp else { return nil }
        return get(client, getSel, id)
    }

    func setLevel(_ value: Float) {
        guard let client, let id = keyboardID, let set = setImp else { return }
        _ = set(client, setSel, min(max(value, 0), 1), id)
    }
}

class KeyboardBrightnessViewController: SliderTouchBarItem {
    init(identifier: NSTouchBarItem.Identifier, refreshInterval: Double, image: NSImage? = nil) {
        super.init(identifier: identifier, image: image)
        sliderItem.isEnabled = KeyboardBacklight.shared.isAvailable
        sliderItem.floatValue = (KeyboardBacklight.shared.level ?? 0) * 100
        startPolling(every: refreshInterval) { [weak self] in
            self?.refresh()
        }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func userDidChangeLevel(_ normalized: Float) {
        KeyboardBacklight.shared.setLevel(normalized)
    }

    private func refresh() {
        guard let level = KeyboardBacklight.shared.level else { return }
        updateDisplayedLevel(level)
    }
}
