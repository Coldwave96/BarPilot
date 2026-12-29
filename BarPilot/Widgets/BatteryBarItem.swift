//
//  BatteryBarItem.swift
//  BarPilot
//
//  Created by Anton Palgunov on 18/04/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import AppKit
import Foundation
import IOKit.ps

class BatteryBarItem: CustomButtonTouchBarItem {
    private let batteryInfo = BatteryInfo()

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: " ")

        batteryInfo.start { [weak self] in
            self?.refresh()
        }
        refresh()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func refresh() {
        attributedTitle = batteryInfo.formattedInfo()
    }

    deinit {
        batteryInfo.stop()
    }
}

private final class BatteryInfo {
    private var hasBattery = false
    private var current = 0
    private var timeToEmpty = 0
    private var timeToFull = 0
    private var isCharging = false
    private var powerSourceState = ""
    private var notifyBlock: () -> Void = {}
    private var loop: CFRunLoopSource?

    func start(notifyBlock: @escaping () -> Void) {
        self.notifyBlock = notifyBlock
        let context = Unmanaged.passUnretained(self).toOpaque()
        loop = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            Unmanaged<BatteryInfo>.fromOpaque(context).takeUnretainedValue().notifyBlock()
        }, context).takeRetainedValue()
        CFRunLoopAddSource(CFRunLoopGetMain(), loop, CFRunLoopMode.defaultMode)
    }

    func stop() {
        notifyBlock = {}
        guard let loop else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(), loop, CFRunLoopMode.defaultMode)
        self.loop = nil
    }

    private func readPowerSourceInfo() {
        hasBattery = false
        current = 0
        timeToEmpty = 0
        timeToFull = 0
        isCharging = false
        powerSourceState = ""

        let psInfo = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let psList = IOPSCopyPowerSourcesList(psInfo).takeRetainedValue() as [CFTypeRef]

        for ps in psList {
            guard let psDesc = IOPSGetPowerSourceDescription(psInfo, ps)?.takeUnretainedValue() as? [String: Any],
                  (psDesc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            hasBattery = true
            current = psDesc[kIOPSCurrentCapacityKey] as? Int ?? 0
            timeToEmpty = psDesc[kIOPSTimeToEmptyKey] as? Int ?? 0
            timeToFull = psDesc[kIOPSTimeToFullChargeKey] as? Int ?? 0
            isCharging = psDesc[kIOPSIsChargingKey] as? Bool ?? false
            powerSourceState = psDesc[kIOPSPowerSourceStateKey] as? String ?? ""
            break
        }
    }

    private func formattedTime(_ minutes: Int) -> String {
        guard minutes > 0 else { return "" }
        return String(format: " %d:%02d", minutes / 60, minutes % 60)
    }

    func formattedInfo() -> NSAttributedString {
        readPowerSourceInfo()
        guard hasBattery else {
            return "AC".defaultTouchbarAttributedString
        }

        let onAC = powerSourceState == kIOPSACPowerValue
        let timeRemaining = formattedTime(onAC ? timeToFull : timeToEmpty)
        let color: NSColor = (current <= 10 && !onAC) ? .red : .white

        let font = NSFont.systemFont(ofSize: 15)
        let attributes: [NSAttributedString.Key: Any] = [.foregroundColor: color, .font: font, .baselineOffset: 1]
        let newTitle = NSMutableAttributedString()
        let iconName = isCharging ? "battery-charging" : "battery"
        if let icon = IconLibrary.inlineIcon(iconName, color: color, font: font) {
            newTitle.append(icon)
            newTitle.addAttributes([.baselineOffset: 1], range: NSRange(location: 0, length: newTitle.length))
            newTitle.append(NSAttributedString(string: " ", attributes: attributes))
        } else if isCharging {
            newTitle.append(NSAttributedString(string: "⚡️", attributes: attributes))
        }
        newTitle.append(NSAttributedString(string: "\(current)%", attributes: attributes))
        let mainLength = newTitle.length
        if !timeRemaining.isEmpty {
            let subAttrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: color,
                .font: NSFont.systemFont(ofSize: 8, weight: .regular),
                .baselineOffset: 7,
            ]
            newTitle.append(NSAttributedString(string: timeRemaining, attributes: subAttrs))
        }
        newTitle.setAlignment(.center, range: NSRange(location: 0, length: mainLength))
        return newTitle
    }
}
