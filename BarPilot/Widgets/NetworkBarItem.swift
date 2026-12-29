//
//  NetworkBarItem.swift
//  BarPilot
//
//  Created by Anton Palgunov on 23/02/2019.
//  Copyright © 2019 Anton Palgunov. All rights reserved.
//

import AppKit
import Darwin
import Foundation

class NetworkBarItem: CustomButtonTouchBarItem {
    private static let titleFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .light)

    private let flip: Bool
    private let units: String
    private var timer: Timer?
    private var previousSample: (inBytes: UInt64, outBytes: UInt64, time: TimeInterval)?

    init(identifier: NSTouchBarItem.Identifier, flip: Bool = false, units: String) {
        self.flip = flip
        self.units = units
        super.init(identifier: identifier, title: " ")
        previousSample = Self.readByteCounters()
        timer = Timer.widgetTimer(every: 1) { [weak self] in self?.sample() }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        timer?.invalidate()
    }

    private func sample() {
        guard let current = Self.readByteCounters() else { return }
        defer { previousSample = current }
        guard let previous = previousSample else { return }
        let dt = current.time - previous.time
        guard dt > 0 else { return }

        let downDelta = current.inBytes >= previous.inBytes ? current.inBytes - previous.inBytes : 0
        let upDelta = current.outBytes >= previous.outBytes ? current.outBytes - previous.outBytes : 0
        let downRate = UInt64(Double(downDelta) / dt)
        let upRate = UInt64(Double(upDelta) / dt)
        setTitle(up: formattedSpeed(upRate), down: formattedSpeed(downRate))
    }

    private static func readByteCounters() -> (inBytes: UInt64, outBytes: UInt64, time: TimeInterval)? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }

        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            if isUp && !isLoopback,
               let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
               let data = current.pointee.ifa_data?.assumingMemoryBound(to: if_data.self) {
                totalIn &+= UInt64(data.pointee.ifi_ibytes)
                totalOut &+= UInt64(data.pointee.ifi_obytes)
            }
            pointer = current.pointee.ifa_next
        }
        return (totalIn, totalOut, ProcessInfo.processInfo.systemUptime)
    }

    private func formattedSpeed(_ speed: UInt64) -> String {
        let value = Double(speed)
        switch units {
        case "B/s":
            return String(format: "%.0f B/s", value)
        case "KB/s":
            return String(format: "%.1f KB/s", value / 1024)
        case "MB/s":
            return String(format: "%.1f MB/s", value / (1024 * 1024))
        case "GB/s":
            return String(format: "%.2f GB/s", value / (1024 * 1024 * 1024))
        default:
            if speed < 1024 {
                return String(format: "%.0f B/s", value)
            } else if speed < 1024 * 1024 {
                return String(format: "%.1f KB/s", value / 1024)
            } else if speed < 1024 * 1024 * 1024 {
                return String(format: "%.1f MB/s", value / (1024 * 1024))
            } else {
                return String(format: "%.2f GB/s", value / (1024 * 1024 * 1024))
            }
        }
    }

    private func appendSpeed(to target: NSMutableAttributedString, arrow: String, color: NSColor, text: String, newline: Bool) {
        let prefix = newline ? "\n" + arrow : arrow
        target.append(NSAttributedString(string: prefix, attributes: [.foregroundColor: color, .font: Self.titleFont]))
        target.append(NSAttributedString(string: text, attributes: [.font: Self.titleFont]))
    }

    private func setTitle(up: String, down: String) {
        let newTitle = NSMutableAttributedString()
        if flip {
            appendSpeed(to: newTitle, arrow: "↑", color: .blue, text: up, newline: false)
            appendSpeed(to: newTitle, arrow: "↓", color: .red, text: down, newline: true)
        } else {
            appendSpeed(to: newTitle, arrow: "↓", color: .red, text: down, newline: false)
            appendSpeed(to: newTitle, arrow: "↑", color: .blue, text: up, newline: true)
        }
        attributedTitle = newTitle
    }
}
