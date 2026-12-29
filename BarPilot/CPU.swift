//
//  CPU.swift
//  BarPilot
//
//  Based on SystemEye (MIT License).
//

import Foundation

private let hostCPULoadInfoCount: mach_msg_type_number_t =
    UInt32(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)

enum CPU {
    private static var loadPrevious = host_cpu_load_info()

    /// System-wide CPU usage percentages (system, user, idle, nice) since the previous call.
    static func systemUsage() -> (system: Double, user: Double, idle: Double, nice: Double) {
        let load = hostCPULoadInfo

        let userDiff = Double(load.cpu_ticks.0 &- loadPrevious.cpu_ticks.0)
        let sysDiff  = Double(load.cpu_ticks.1 &- loadPrevious.cpu_ticks.1)
        let idleDiff = Double(load.cpu_ticks.2 &- loadPrevious.cpu_ticks.2)
        let niceDiff = Double(load.cpu_ticks.3 &- loadPrevious.cpu_ticks.3)

        loadPrevious = load

        let totalTicks = sysDiff + userDiff + niceDiff + idleDiff
        guard totalTicks > 0 else {
            return (0, 0, 100, 0)
        }

        return (
            sysDiff  / totalTicks * 100.0,
            userDiff / totalTicks * 100.0,
            idleDiff / totalTicks * 100.0,
            niceDiff / totalTicks * 100.0
        )
    }

    private static var hostCPULoadInfo: host_cpu_load_info {
        var size = hostCPULoadInfoCount
        var hostInfo = host_cpu_load_info()
        let hostPort = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, hostPort) }

        let result = withUnsafeMutablePointer(to: &hostInfo) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(hostPort, HOST_CPU_LOAD_INFO, $0, &size)
            }
        }

        #if DEBUG
        if result != KERN_SUCCESS {
            NSLog("BarPilot CPU: host_statistics failed with kern_result_t = %d", result)
        }
        #endif

        return hostInfo
    }
}
