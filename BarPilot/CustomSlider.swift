//
//  CustomSlider.swift
//  BarPilot
//
//  Created by Anton Palgunov on 15/04/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import AppKit

class CustomSliderCell: NSSliderCell {
    /// Template knobs (the outline icons) are stored pre-tinted white: drawn as-is they are black and
    /// disappear on the black Touch Bar. Colour images are kept unchanged.
    var knobImage: NSImage? {
        didSet { knobImage = Self.touchBarKnob(knobImage) }
    }

    /// didSet does not run for assignments inside this class's own initializers, so init(knob:) calls this too.
    private static func touchBarKnob(_ image: NSImage?) -> NSImage? {
        guard let image, image.isTemplate else { return image }
        return IconLibrary.tinted(image, color: .white)
    }

    private var barRect: NSRect = .zero

    required init(coder aDecoder: NSCoder) {
        super.init(coder: aDecoder)
    }

    override init() {
        super.init()
    }

    init(knob: NSImage?) {
        super.init()
        knobImage = Self.touchBarKnob(knob)
    }

    override func drawKnob(_ knobRect: NSRect) {
        guard let knobImage, barRect.width > 0 else {
            super.drawKnob(knobRect)
            return
        }

        // Fit the knob to the control's height and centre it vertically.
        let height = controlView?.bounds.height ?? knobRect.height
        let side = min(knobImage.size.height, max(height - 2, 1))
        let width = knobImage.size.width * side / max(knobImage.size.height, 1)
        let x = (knobRect.origin.x * (barRect.width - (width - knobRect.width)) / barRect.width) + 1
        let y = (height - side) / 2

        // Clear the track under the knob so the white icon stays readable over the bright active part.
        let knobFrame = NSRect(x: x, y: y, width: width, height: side)
        NSColor.black.setFill()
        NSBezierPath(roundedRect: knobFrame.insetBy(dx: -2, dy: 0), xRadius: 4, yRadius: 4).fill()
        knobImage.draw(
            in: knobFrame,
            from: .zero,
            operation: .sourceOver,
            fraction: 1,
            respectFlipped: true,
            hints: nil
        )
    }

    override func drawBar(inside aRect: NSRect, flipped _: Bool) {
        barRect = aRect

        let barRadius: CGFloat = 2
        var bgRect = aRect
        bgRect.size.height = 4

        NSColor(white: 0.3, alpha: 1).setFill()
        NSBezierPath(roundedRect: bgRect, xRadius: barRadius, yRadius: barRadius).fill()

        let range = maxValue - minValue
        let fraction = range > 0 ? min(1, max(0, (doubleValue - minValue) / range)) : 0
        var activeRect = bgRect
        activeRect.size.width = bgRect.width * CGFloat(fraction)
        NSColor(white: 0.85, alpha: 1).setFill()
        NSBezierPath(roundedRect: activeRect, xRadius: barRadius, yRadius: barRadius).fill()
    }
}

class CustomSlider: NSSlider {
    /// When the user last moved the slider. The widgets poll or observe the system value; applying that
    /// while a finger is on the slider made the knob jump back to a value that was already outdated.
    private var lastUserChange = Date.distantPast

    /// How long after the last user movement system values are ignored. Long enough to cover the
    /// brightness ramp and the CoreAudio notification delay after a drag ends.
    static let userChangeHoldTime: TimeInterval = 1.0

    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        // The cell sends the action for every movement of a continuous slider, so this marks user input only.
        lastUserChange = Date()
        return super.sendAction(action, to: target)
    }

    /// Shows a value read from the system, unless the user is moving the slider or the value is unchanged
    /// (which would only redraw it).
    func showSystemValue(_ value: Float) {
        guard Date().timeIntervalSince(lastUserChange) > Self.userChangeHoldTime,
              abs(floatValue - value) >= 0.5 else { return }
        floatValue = value
    }

    convenience init(knob: NSImage) {
        self.init()
        cell = CustomSliderCell(knob: knob)
    }

    /// An NSSlider has no intrinsic width, so on the Touch Bar a slider without a preset "width" collapsed
    /// to ~2 pt and looked missing (measured on an M1). This default sits below the required constraint
    /// that a preset "width" installs (TouchBarController setWidth), so an explicit width still wins.
    static let defaultTouchBarWidth: CGFloat = 150

    func applyDefaultTouchBarWidth() {
        let constraint = widthAnchor.constraint(equalToConstant: CustomSlider.defaultTouchBarWidth)
        constraint.priority = .defaultHigh
        constraint.isActive = true
    }
}

/// Shared base class for Touch Bar slider widgets (volume, display brightness, keyboard backlight).
/// Handles CustomSlider setup, Touch Bar width, preview notifications, and optional polling.
class SliderTouchBarItem: NSCustomTouchBarItem, TouchBarPreviewSource {
    let previewChanges = PreviewChanges()
    let sliderItem: CustomSlider
    private var pollTimer: Timer?

    init(identifier: NSTouchBarItem.Identifier, image: NSImage? = nil) {
        sliderItem = image.map(CustomSlider.init(knob:)) ?? CustomSlider()
        super.init(identifier: identifier)

        sliderItem.target = self
        sliderItem.action = #selector(handleSliderChanged(_:))
        sliderItem.minValue = 0.0
        sliderItem.maxValue = 100.0

        view = sliderItem
        sliderItem.applyDefaultTouchBarWidth()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        pollTimer?.invalidate()
    }

    /// Starts main-runloop polling with a weak capture so replaced items deallocate cleanly.
    func startPolling(every interval: TimeInterval, action: @escaping () -> Void) {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: max(0.1, interval), repeats: true) { _ in action() }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func updateDisplayedLevel(_ normalized: Float) {
        let before = sliderItem.floatValue
        sliderItem.showSystemValue(normalized * 100)
        if sliderItem.floatValue != before {
            previewChanges.send()
        }
    }

    @objc private func handleSliderChanged(_ sender: Any) {
        guard let slider = sender as? NSSlider else { return }
        previewChanges.send()
        userDidChangeLevel(slider.floatValue / 100.0)
    }

    /// Subclasses override to apply a user-selected 0...1 level.
    func userDidChangeLevel(_ normalized: Float) {}
}
