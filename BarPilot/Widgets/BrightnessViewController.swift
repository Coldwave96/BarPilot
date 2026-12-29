import AppKit
import IOKit

class BrightnessViewController: SliderTouchBarItem {
    init(identifier: NSTouchBarItem.Identifier, refreshInterval: Double, image: NSImage? = nil) {
        super.init(identifier: identifier, image: image, usesDynamicKnob: image == nil)
        let initial = getBrightness()
        sliderItem.floatValue = initial * 100
        updateDynamicKnob(symbolName: DynamicSliderIcon.brightnessSymbolName(level: initial))
        startPolling(every: refreshInterval) { [weak self] in
            self?.updateBrightnessSlider()
        }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func userDidChangeLevel(_ normalized: Float) {
        updateDynamicKnob(symbolName: DynamicSliderIcon.brightnessSymbolName(level: normalized))
        setBrightness(level: normalized)
    }

    private func updateBrightnessSlider() {
        let level = getBrightness()
        updateDisplayedLevel(level)
        if !sliderItem.isHoldingUserChange {
            updateDynamicKnob(symbolName: DynamicSliderIcon.brightnessSymbolName(level: level))
        }
    }

    // Apple Silicon has no IODisplayConnect service, and CoreDisplay's user-brightness calls do not reliably
    // drive the built-in panel. DisplayServices is loaded with dlopen/dlsym so the app still launches if a
    // future macOS drops the framework; CoreDisplay / IODisplayConnect remain as fallbacks (Intel Macs).
    private typealias DSGetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias DSSetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private static let displayServices: (get: DSGetBrightness, set: DSSetBrightness)? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY) else {
            return nil
        }
        guard let g = dlsym(handle, "DisplayServicesGetBrightness"),
              let s = dlsym(handle, "DisplayServicesSetBrightness") else {
            dlclose(handle)
            return nil
        }
        return (unsafeBitCast(g, to: DSGetBrightness.self), unsafeBitCast(s, to: DSSetBrightness.self))
    }()

    // Prefer the built-in display (the Touch Bar belongs to the internal panel), else the main display.
    private var targetDisplay: CGDirectDisplayID {
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        if CGGetActiveDisplayList(16, &ids, &count) == .success,
           let builtin = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) {
            return builtin
        }
        return CGMainDisplayID()
    }

    private func getBrightness() -> Float32 {
        let display = targetDisplay
        if let ds = Self.displayServices {
            var level: Float = 0
            if ds.get(display, &level) == 0 { return level }
        }
        let level = Float32(CoreDisplay_Display_GetUserBrightness(Int32(bitPattern: display)))
        if level >= 0 && level <= 1 { return level }
        // Last resort for Intel Macs that expose IODisplayConnect.
        var ioLevel: Float32 = 0.5
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"))
        if service != 0 {
            IODisplayGetFloatParameter(service, 0, kIODisplayBrightnessKey as CFString, &ioLevel)
            IOObjectRelease(service)
        }
        return ioLevel
    }

    private func setBrightness(level: Float) {
        let display = targetDisplay
        if let ds = Self.displayServices, ds.set(display, level) == 0 { return }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IODisplayConnect"))
        if service != 0 {
            IODisplaySetFloatParameter(service, 1, kIODisplayBrightnessKey as CFString, level)
            IOObjectRelease(service)
        } else {
            CoreDisplay_Display_SetUserBrightness(Int32(bitPattern: display), Double(level))
        }
    }
}
