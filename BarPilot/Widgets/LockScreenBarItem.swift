//
//  LockScreenBarItem.swift
//  BarPilot
//
//  Immediate system lock-screen button (using login.framework's SACLockScreenImmediate
//  with pmset displaysleepnow fallback) and optional Screen Saver launcher button.
//

import AppKit
import Darwin

final class LockScreenBarItem: CustomButtonTouchBarItem {
    private typealias LockScreenImmediateFn = @convention(c) () -> Void

    private static let lockScreenFn: LockScreenImmediateFn? = {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY) else {
            return nil
        }
        guard let sym = dlsym(handle, "SACLockScreenImmediate") else {
            dlclose(handle)
            return nil
        }
        return unsafeBitCast(sym, to: LockScreenImmediateFn.self)
    }()

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")
        image = IconLibrary.image(named: "lock-screen") ?? IconLibrary.symbolImage(named: "lock.fill")
        actions.append(ItemAction(trigger: .singleTap) {
            Self.lockScreenNow()
        })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static func lockScreenNow() {
        if let lock = lockScreenFn {
            lock()
            return
        }
        Process.launchExecutable("/usr/bin/pmset", arguments: ["displaysleepnow"])
    }
}

final class ScreenSaverBarItem: CustomButtonTouchBarItem {
    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")
        image = IconLibrary.image(named: "screen-saver") ?? IconLibrary.symbolImage(named: "sparkles.tv")
        actions.append(ItemAction(trigger: .singleTap) {
            let url = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                if let error {
                    NSLog("BarPilot ScreenSaver: failed to launch screen saver: \(error)")
                }
            }
        })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
