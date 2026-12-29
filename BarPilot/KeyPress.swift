//
//  KeyPress.swift
//  BarPilot
//
//  Created by Anton Palgunov on 17/03/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import CoreGraphics
import Foundation

private func postKeyEvent(keyCode: CGKeyCode, flags: CGEventFlags = []) {
    let source = CGEventSource(stateID: .hidSystemState)
    let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true)
    let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false)
    if !flags.isEmpty {
        keyDown?.flags = flags
        keyUp?.flags = flags
    }
    keyDown?.post(tap: .cghidEventTap)
    keyUp?.post(tap: .cghidEventTap)
}

struct GenericKeyPress {
    var keyCode: CGKeyCode

    func send() {
        postKeyEvent(keyCode: keyCode)
    }
}

struct GenericKeyCombo {
    var keyCode: CGKeyCode
    var modifiers: [String]

    func send() {
        let flags = modifiers.reduce(CGEventFlags()) { result, modifier in
            switch modifier.lowercased() {
            case "command": return result.union(.maskCommand)
            case "option", "alternate": return result.union(.maskAlternate)
            case "control": return result.union(.maskControl)
            case "shift": return result.union(.maskShift)
            default: return result
            }
        }
        postKeyEvent(keyCode: keyCode, flags: flags)
    }
}

func HIDPostAuxKey(_ key: Int32) {
    guard let code = UInt8(exactly: key) else { return }
    MediaKeys.hidPostAuxKey(code)
}
