//
//  SwipeItem.swift
//  BarPilot
//
//  Created by Fedor Zaitsev on 3/29/20.
//  Copyright © 2020 Anton Palgunov. All rights reserved.
//

import AppKit
import Foundation

class SwipeItem: NSCustomTouchBarItem {
    private let scriptApple: NSAppleScript?
    private let scriptBash: String?
    private let direction: String
    private let fingers: Int
    private let minOffset: Float

    init(identifier: NSTouchBarItem.Identifier, direction: String, fingers: Int, minOffset: Float, sourceApple: SourceProtocol?, sourceBash: SourceProtocol?) {
        self.direction = direction
        self.fingers = fingers
        self.scriptBash = sourceBash?.string
        self.scriptApple = sourceApple?.appleScript
        self.minOffset = minOffset
        super.init(identifier: identifier)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func processEvent(offset: CGFloat, fingers: Int) {
        guard self.fingers == fingers else { return }
        if (direction == "right" && Float(offset) > minOffset) || (direction == "left" && Float(offset) < -minOffset) {
            execute()
        }
    }

    private func execute() {
        if let scriptApple {
            DispatchQueue.appleScriptQueue.async {
                var error: NSDictionary?
                scriptApple.executeAndReturnError(&error)
                if let error {
                    NSLog("BarPilot SwipeItem AppleScript error: %@", error)
                }
            }
        }
        if let scriptBash {
            DispatchQueue.shellScriptQueue.async {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: Process.userShellPath)
                task.arguments = ["-c", scriptBash]
                do {
                    try task.run()
                    task.waitUntilExit()
                    if task.terminationStatus != 0 {
                        NSLog("BarPilot SwipeItem shell error (status %d)", task.terminationStatus)
                    }
                } catch {
                    NSLog("BarPilot SwipeItem failed to launch shell: %@", error.localizedDescription)
                }
            }
        }
    }
}
