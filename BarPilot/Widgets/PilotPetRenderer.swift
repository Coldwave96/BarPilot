//
//  PilotPetRenderer.swift
//  BarPilot
//
//  CoreGraphics pixel-art renderer for the original BarPilot aviator cat and Pomodoro state machine.
//

import AppKit
import CoreGraphics
import Foundation

enum PilotPetRenderer {
    static let maxFPS: Double = 12.0
    static let gridWidth = 16
    static let gridHeight = 16

    /// Strictly capped at <= 12 FPS for every state.
    static func frameInterval(for state: PilotState) -> TimeInterval {
        let interval: TimeInterval
        switch state {
        case .idle: interval = 0.5            // 2 FPS
        case .working: interval = 1.0 / 6.0   // 6 FPS
        case .waiting: interval = 0.25        // 4 FPS
        case .done: interval = 1.0 / 6.0      // 6 FPS
        case .error: interval = 1.0 / 6.0     // 6 FPS
        }
        return max(interval, 1.0 / maxFPS)
    }

    static func frameCount(for state: PilotState) -> Int {
        frames(for: state).count
    }

    static func accentColor(for state: PilotState) -> NSColor {
        switch state {
        case .idle: return NSColor(white: 1, alpha: 0.22)
        case .working: return NSColor(srgbRed: 0.27, green: 0.86, blue: 1.0, alpha: 0.85)
        case .waiting: return NSColor(srgbRed: 1.0, green: 0.83, blue: 0.0, alpha: 0.95)
        case .done: return NSColor(srgbRed: 0.32, green: 0.82, blue: 0.54, alpha: 0.95)
        case .error: return NSColor(srgbRed: 1.0, green: 0.27, blue: 0.23, alpha: 0.95)
        }
    }

    static func textColor(for state: PilotState) -> NSColor {
        switch state {
        case .idle: return NSColor(white: 0.90, alpha: 0.72)
        case .working: return NSColor(srgbRed: 0.70, green: 0.95, blue: 1.0, alpha: 1.0)
        case .waiting: return NSColor(srgbRed: 1.0, green: 0.88, blue: 0.20, alpha: 1.0)
        case .done: return NSColor(srgbRed: 0.55, green: 0.95, blue: 0.68, alpha: 1.0)
        case .error: return NSColor(srgbRed: 1.0, green: 0.50, blue: 0.45, alpha: 1.0)
        }
    }

    static func defaultLabel(for state: PilotState) -> String {
        switch state {
        case .idle: return "25:00"
        case .working: return "WORK"
        case .waiting: return "WAIT"
        case .done: return "DONE"
        case .error: return "ERR"
        }
    }

    static func frames(for state: PilotState) -> [[String]] {
        switch state {
        case .idle: return idleFrames
        case .working: return workingFrames
        case .waiting: return waitingFrames
        case .done: return doneFrames
        case .error: return errorFrames
        }
    }

    private static let cacheLock = NSLock()
    private static var imageCache: [String: CGImage] = [:]

    static func cgImage(for state: PilotState, frame: Int) -> CGImage {
        let stateFrames = frames(for: state)
        let index = ((frame % stateFrames.count) + stateFrames.count) % stateFrames.count
        let key = "\(state.rawValue)#\(index)"

        cacheLock.lock()
        if let cached = imageCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let image = rasterize(matrix: stateFrames[index])

        cacheLock.lock()
        imageCache[key] = image
        cacheLock.unlock()
        return image
    }

    static func draw(state: PilotState, frame: Int, in context: CGContext, rect: CGRect) {
        let image = cgImage(for: state, frame: frame)
        context.saveGState()
        context.interpolationQuality = .none
        context.setShouldAntialias(false)
        context.draw(image, in: rect)
        context.restoreGState()
    }

    // MARK: - Palette & Rasterization

    private static let palette: [Character: UInt32] = [
        ".": 0x00000000, // transparent
        "k": 0x1F1814FF, // dark outline / eye
        "h": 0x6E4223FF, // leather helmet dark
        "H": 0x9E6538FF, // leather helmet light
        "g": 0xC8D0DBFF, // goggle metal rim
        "l": 0x2C3F59FF, // goggle lens
        "c": 0x42DCFFFF, // working cyan lens
        "w": 0xFFFFFFFF, // white glint
        "f": 0xEBB87AFF, // pilot cat warm fur
        "d": 0xC68C4AFF, // tabby shade / fur dark
        "e": 0xF09EA6FF, // ear inner pink
        "p": 0xE87A88FF, // nose pink
        "o": 0xEE7220FF, // scarf orange
        "O": 0xFFAC42FF, // scarf highlight
        "b": 0x395070FF, // flight suit navy
        "y": 0xFFD400FF, // waiting yellow
        "r": 0xFF3B30FF, // error red
        "s": 0xFFE66DFF, // done gold star
        "m": 0x8F96A3FF, // smoke dark
        "M": 0xD2D8E2FF, // smoke light
        "j": 0x465266FF, // keyboard / joystick base
        "J": 0x7CF5A8FF, // active key indicator
    ]

    private static func rasterize(matrix: [String]) -> CGImage {
        var pixels = [UInt8](repeating: 0, count: gridWidth * gridHeight * 4)
        for (row, line) in matrix.prefix(gridHeight).enumerated() {
            for (col, ch) in line.prefix(gridWidth).enumerated() {
                let rgba = palette[ch] ?? 0
                let offset = (row * gridWidth + col) * 4
                pixels[offset] = UInt8((rgba >> 24) & 0xFF)
                pixels[offset + 1] = UInt8((rgba >> 16) & 0xFF)
                pixels[offset + 2] = UInt8((rgba >> 8) & 0xFF)
                pixels[offset + 3] = UInt8(rgba & 0xFF)
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        let data = Data(pixels)
        let provider = CGDataProvider(data: data as CFData)!
        return CGImage(
            width: gridWidth,
            height: gridHeight,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: gridWidth * 4,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )!
    }

    // MARK: - Original 16×16 Aviator Cat Pixel Matrices

    private static let idleFrames: [[String]] = [
        // Frame 0: relaxed open eyes
        [
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHgglwwgglwwggHh",
            "hHgglllgglllggHh",
            "hhgHggggggggHghh",
            ".hfHffffffffHfh.",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            "..ffbbbbbbbbff..",
            "...dd..bb..dd...",
        ],
        // Frame 1: subtle breathing bob
        [
            "................",
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHgglwwgglwwggHh",
            "hHgglllgglllggHh",
            "hhgHggggggggHghh",
            ".hfHffffffffHfh.",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            "..ffbbbbbbbbff..",
            "...dd..bb..dd...",
        ],
        // Frame 2: blink
        [
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHgglwwgglwwggHh",
            "hHgglllgglllggHh",
            "hhgHggggggggHghh",
            ".hfHffffffffHfh.",
            ".hffkkffffkkffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            "..ffbbbbbbbbff..",
            "...dd..bb..dd...",
        ],
        // Frame 3: goggle glint shift
        [
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHggllwggllwggHh",
            "hHggwllggwllggHh",
            "hhgHggggggggHghh",
            ".hfHffffffffHfh.",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            "..ffbbbbbbbbff..",
            "...dd..bb..dd...",
        ],
    ]

    private static let workingFrames: [[String]] = [
        // Frame 0: left paw taps keyboard
        [
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHggcwwggcwwggHh",
            "hHggcccggcccggHh",
            "hhgHggggggggHghh",
            ".hfHffffffffHfh.",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbb.f..",
            ".jjJJjjjjjjjjjj.",
            ".jjjjjjjjjjjjjj.",
        ],
        // Frame 1: right paw taps keyboard
        [
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHggcwwggcwwggHh",
            "hHggcccggcccggHh",
            "hhgHggggggggHghh",
            ".hfHffffffffHfh.",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "...f.bbbbbbbbff.",
            ".jjjjjjjjjjJJjj.",
            ".jjjjjjjjjjjjjj.",
        ],
        // Frame 2: lean slightly forward + key flash
        [
            "................",
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHggcwcggcwcggHh",
            "hHggcccggcccggHh",
            "hhgHggggggggHghh",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            ".jjjjJJjjJJjjjj.",
            ".jjjjjjjjjjjjjj.",
        ],
        // Frame 3: center burst
        [
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHggcwwggcwwggHh",
            "hHggcccggcccggHh",
            "hhgHggggggggHghh",
            ".hfHffffffffHfh.",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..f.bbbbbbbb.f..",
            ".jjJJjjJJjjJJjj.",
            ".jjjjjjjjjjjjjj.",
        ],
    ]

    private static let waitingFrames: [[String]] = [
        // Frame 0: yellow ! badge bright
        [
            "..hh.......kyyk.",
            ".hHeh..hh..kyyk.",
            ".hHhhhhhhhhkyyk.",
            "hhHHgggggggkyyk.",
            "hHgglwwgglwk..k.",
            "hHgglllggllkyyk.",
            "hhgHgggggggkyyk.",
            ".hfHffffffffkkk.",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            "..ffbbbbbbbbff..",
            "...dd..bb..dd...",
        ],
        // Frame 1: badge pulses up slightly + alert hop
        [
            "...........kyyk.",
            "..hh...hh..kyyk.",
            ".hHeh.hhhhhkyyk.",
            ".hHhhhhhhhhk..k.",
            "hhHHgggggggkyyk.",
            "hHgglwwgglwkyyk.",
            "hHgglllggllk..k.",
            "hhgHggggggggHghh",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            "..ffbbbbbbbbff..",
            "...dd..bb..dd...",
        ],
    ]

    private static let doneFrames: [[String]] = [
        // Frame 0: paws up + stars
        [
            ".s..hh....hh..s.",
            "sssHeh.hh.heHsss",
            ".s.hhhhhhhhhh.s.",
            "hhHHggggggggHHhh",
            "hHgglwwgglwwggHh",
            "hHgglllgglllggHh",
            "hhgHggggggggHghh",
            "ff.HffffffffH.ff",
            "ffhffkffffkffhff",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "....bbbbbbbb....",
            "....bbbbbbbb....",
            "....dd....dd....",
        ],
        // Frame 1: happy hop + stars twinkle
        [
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            "s.hHhhhhhhhhHh.s",
            "hhHHggggggggHHhh",
            "hHgglwwgglwwggHh",
            "hHgglllgglllggHh",
            "ffgHggggggggHgff",
            "ff.HffffffffH.ff",
            ".hffkkffffkkffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "....bbbbbbbb....",
            "....bbbbbbbb....",
            "....dd....dd....",
        ],
        // Frame 2: stars swap corners
        [
            "s...hh....hh...s",
            ".s.Heh.hh.heH.s.",
            "...hhhhhhhhhh...",
            "hhHHggggggggHHhh",
            "hHgglwwgglwwggHh",
            "hHgglllgglllggHh",
            "hhgHggggggggHghh",
            "ff.HffffffffH.ff",
            "ffhffkffffkffhff",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "....bbbbbbbb....",
            "....bbbbbbbb....",
            "....dd....dd....",
        ],
        // Frame 3: bounce low
        [
            "................",
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHgglwwgglwwggHh",
            "hHgglllgglllggHh",
            "hhgHggggggggHghh",
            "ff.HffffffffH.ff",
            "ffhffkffffkffhff",
            ".hfffffppfffffh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "....bbbbbbbb....",
            "....bbbbbbbb....",
            "....dd....dd....",
        ],
    ]

    private static let errorFrames: [[String]] = [
        // Frame 0: smoke puff + red ! badge
        [
            ".mM........krrk.",
            "mM.hh..hh..krrk.",
            ".hHehhhhhhhkrrk.",
            "hhHHgggggggk..k.",
            "hHgglwwgglwkrrk.",
            "hHgglllggllkrrk.",
            "hhgHgggggggkkkk.",
            ".hfHffffffffHfh.",
            ".hffkfkffkfkffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            "..ffbbbbbbbbff..",
            "...dd..bb..dd...",
        ],
        // Frame 1: smoke rises higher
        [
            "M.m.M......krrk.",
            ".m.hh..hh..krrk.",
            ".hHehhhhhhhk..k.",
            "hhHHgggggggkrrk.",
            "hHgglwwgglwkrrk.",
            "hHgglllggllk..k.",
            "hhgHggggggggHghh",
            ".hfHffffffffHfh.",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            "..ffbbbbbbbbff..",
            "...dd..bb..dd...",
        ],
        // Frame 2: smoke drifts right
        [
            "..mM..M....krrk.",
            ".mMhh..hh..krrk.",
            ".hHehhhhhhhkrrk.",
            "hhHHgggggggk..k.",
            "hHgglwwgglwkrrk.",
            "hHgglllggllkrrk.",
            "hhgHgggggggkkkk.",
            ".hfHffffffffHfh.",
            ".hffkfkffkfkffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "..ffbbbbbbbbff..",
            "..ffbbbbbbbbff..",
            "...dd..bb..dd...",
        ],
    ]
}

/// Pure 25-minute Pomodoro timer state machine used by PilotPetTouchBarItem.
struct PilotPetPomodoro: Equatable {
    static let defaultDuration: TimeInterval = 25 * 60

    enum Phase: Equatable {
        case stopped
        case running(endDate: Date)
        case paused(remaining: TimeInterval)
    }

    let duration: TimeInterval
    private(set) var phase: Phase = .stopped

    init(duration: TimeInterval = PilotPetPomodoro.defaultDuration) {
        self.duration = max(1, duration)
    }

    var isRunning: Bool {
        if case .running = phase { return true }
        return false
    }

    var isPaused: Bool {
        if case .paused = phase { return true }
        return false
    }

    mutating func toggle(now: Date = Date()) {
        switch phase {
        case .stopped:
            phase = .running(endDate: now.addingTimeInterval(duration))
        case let .running(endDate):
            let remaining = max(1, endDate.timeIntervalSince(now))
            phase = .paused(remaining: remaining)
        case let .paused(remaining):
            phase = .running(endDate: now.addingTimeInterval(max(1, remaining)))
        }
    }

    mutating func reset() {
        phase = .stopped
    }

    /// Returns true once when a running countdown reaches 0 and resets to `.stopped`.
    mutating func tick(now: Date = Date()) -> Bool {
        guard case let .running(endDate) = phase else { return false }
        if endDate.timeIntervalSince(now) <= 0 {
            phase = .stopped
            return true
        }
        return false
    }

    func remainingSeconds(at now: Date = Date()) -> Int? {
        switch phase {
        case .stopped:
            return nil
        case let .running(endDate):
            return max(0, Int(ceil(endDate.timeIntervalSince(now))))
        case let .paused(remaining):
            return max(0, Int(ceil(remaining)))
        }
    }

    func formattedCountdown(at now: Date = Date()) -> String? {
        guard let seconds = remainingSeconds(at: now) else { return nil }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }
}
