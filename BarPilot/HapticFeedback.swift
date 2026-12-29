//
//  HapticFeedback.swift
//  BarPilot
//
//  Created by Anton Palgunov on 09/04/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import IOKit

final class HapticFeedback {
    // Fallback IDs, only used when runtime discovery (see discoverDeviceIDs) finds nothing usable.
    private let fallbackDeviceIDs: [UInt64] = [
        0x200_0000_0100_0000,   // MacBook Pro 2016/2017
        0x300_0000_8050_0000,   // MacBook Pro 2019/2018
        0x200_0000_0000_0024,   // MacBook Pro (13-inch, M1, 2020)
        0x200_0000_0000_0023,   // MacBook Pro M1 13-Inch 2020 with 1tb
    ]

    enum HapticType: Int32 {
        case back = 1
        case click = 2
        case strong = 6
    }

    private var actuatorRef: CFTypeRef?

    static let instance = HapticFeedback()

    private init() {
        recreateDevice()
    }

    /// Reads "Multitouch ID" of every AppleMultitouchDevice in the IORegistry.
    private func discoverDeviceIDs() -> [UInt64] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleMultitouchDevice"), &iterator) == KERN_SUCCESS else {
            return []
        }
        defer { IOObjectRelease(iterator) }

        var ids: [UInt64] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            if let prop = IORegistryEntryCreateCFProperty(service, "Multitouch ID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
               let number = prop as? NSNumber {
                ids.append(number.uint64Value)
            }
        }
        return ids
    }

    private func recreateDevice() {
        if let actuatorRef = self.actuatorRef {
            MTActuatorClose(actuatorRef)
            self.actuatorRef = nil
        }

        var candidates = discoverDeviceIDs()
        for id in fallbackDeviceIDs where !candidates.contains(id) { candidates.append(id) }

        for deviceID in candidates {
            guard let actuator = MTActuatorCreateFromDeviceID(deviceID)?.takeRetainedValue() else { continue }
            if MTActuatorOpen(actuator) == kIOReturnSuccess {
                MTActuatorClose(actuator)
                self.actuatorRef = actuator
                return
            }
        }
    }

    private func openActuatorIfPossible() -> CFTypeRef? {
        guard AppSettings.hapticFeedbackState else { return nil }
        guard let actuatorRef = self.actuatorRef else {
            #if DEBUG
            print("BarPilot HapticFeedback: no haptic actuator available")
            #endif
            return nil
        }

        guard MTActuatorOpen(actuatorRef) == kIOReturnSuccess else {
            #if DEBUG
            print("BarPilot HapticFeedback: MTActuatorOpen failed, recreating device")
            #endif
            recreateDevice()
            return nil
        }

        return actuatorRef
    }

    func tap(type: HapticType) {
        guard let actuator = openActuatorIfPossible() else { return }
        defer { _ = MTActuatorClose(actuator) }

        let result = MTActuatorActuate(actuator, type.rawValue, 0, 0, 0)
        #if DEBUG
        if result != kIOReturnSuccess {
            print("BarPilot HapticFeedback: MTActuatorActuate failed (\(result))")
        }
        #else
        _ = result
        #endif
    }
}
