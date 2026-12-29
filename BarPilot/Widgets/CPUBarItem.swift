//
//  CPUBarItem.swift
//  BarPilot
//
//  Created by bobrosoft on 17/08/2021.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import AppKit
import Foundation

class CPUBarItem: CustomButtonTouchBarItem {
    private var timer: Timer?
    private let defaultSingleTapScript: NSAppleScript? = "activate application \"Activity Monitor\"\rtell application \"System Events\"\r\ttell process \"Activity Monitor\"\r\t\ttell radio button \"CPU\" of radio group 1 of group 2 of toolbar 1 of window 1 to perform action \"AXPress\"\r\tend tell\rend tell".appleScript

    init(identifier: NSTouchBarItem.Identifier, refreshInterval: TimeInterval) {
        super.init(identifier: identifier, title: "⏳")
        image = IconLibrary.image(named: "cpu")
        showLoadingPlaceholder()

        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.defaultTapAction() })

        timer = Timer.widgetTimer(every: max(0.5, refreshInterval)) { [weak self] in self?.refresh() }
        refresh()
    }

    deinit {
        timer?.invalidate()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func refresh() {
        let usage = 100 - CPU.systemUsage().idle
        guard usage.isFinite else { return }

        var color: NSColor?
        var bgColor: NSColor?
        if usage > 70 {
            color = .black
            bgColor = .yellow
        } else if usage > 30 {
            color = .yellow
        }

        let attrTitle = NSMutableAttributedString(attributedString: String(format: "%.1f%%", usage).defaultTouchbarAttributedString)
        if let color {
            attrTitle.addAttributes([.foregroundColor: color], range: NSRange(location: 0, length: attrTitle.length))
        }
        attributedTitle = attrTitle
        backgroundColor = bgColor
    }

    private func defaultTapAction() {
        guard let script = defaultSingleTapScript else { return }
        DispatchQueue.appleScriptQueue.async {
            script.executeAndReturnError(nil)
        }
    }
}
