//
//  WidgetProtocol.swift
//  BarPilot
//
//  Shared main-runloop timer helper for Touch Bar widgets.
//

import Foundation

extension Timer {
    /// Widget timers live on the main run loop. Callers capture their owner weakly and
    /// invalidate the timer on release, including when only a preview was using a group.
    @MainActor static func widgetTimer(every interval: TimeInterval, mode: RunLoop.Mode = .default,
                                       action: @escaping @MainActor () -> Void) -> Timer {
        let timer = Timer(timeInterval: max(0.1, interval), repeats: true) { _ in
            MainActor.assumeIsolated { action() }
        }
        RunLoop.main.add(timer, forMode: mode)
        return timer
    }
}
