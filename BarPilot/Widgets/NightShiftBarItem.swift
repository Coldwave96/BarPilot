//
//  NightShiftBarItem.swift
//  BarPilot
//
//  Created by Anton Palgunov on 28/08/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Foundation

class NightShiftBarItem: CustomButtonTouchBarItem {
    private let nsclient = CBBlueLightClient()
    private var timer: Timer?
    private var lastRenderedState: Bool?

    private var isNightShiftEnabled: Bool {
        var status = Status()
        nsclient.getBlueLightStatus(&status)
        return status.enabled.boolValue
    }

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")
        isBordered = false
        setWidth(value: 28)

        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.nightShiftAction() })
        timer = Timer.widgetTimer(every: 1) { [weak self] in self?.refresh() }
        refresh()
    }

    deinit { timer?.invalidate() }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func nightShiftAction() {
        nsclient.setEnabled(!isNightShiftEnabled)
        refresh()
    }

    private func refresh() {
        let enabled = isNightShiftEnabled
        guard enabled != lastRenderedState else { return }
        lastRenderedState = enabled
        image = IconLibrary.image(named: enabled ? "night-shift-on" : "night-shift-off")
    }
}
