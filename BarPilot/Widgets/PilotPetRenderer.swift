//
//  PilotPetRenderer.swift
//  BarPilot
//
//  CoreGraphics 16×16 pixel-art renderer for BarPilot's multi-species Touch Bar pets.
//

import AppKit
import CoreGraphics
import Foundation

enum PetLocomotion: Equatable {
    case ground
    case swim
    case fly
}

enum PetSpecies: String, Codable, CaseIterable, Identifiable {
    case aviatorCat
    case shiba
    case penguin
    case miniBot
    case koi
    case eagle

    var id: String { rawValue }

    var locomotion: PetLocomotion {
        switch self {
        case .koi: return .swim
        case .eagle: return .fly
        case .aviatorCat, .shiba, .penguin, .miniBot: return .ground
        }
    }

    var localizedName: String {
        switch self {
        case .aviatorCat: return L10n.tr("Aviator Cat")
        case .shiba: return L10n.tr("Pixel Shiba")
        case .penguin: return L10n.tr("Little Penguin")
        case .miniBot: return L10n.tr("Mini Bot")
        case .koi: return L10n.tr("Koi Fish")
        case .eagle: return L10n.tr("Eagle")
        }
    }
}

enum PetPreferences {
    static let speciesDefaultsKey = "com.coldwave96.BarPilot.pet.species"
    static let speciesDidChange = Notification.Name("com.coldwave96.BarPilot.petSpeciesDidChange")

    static var species: PetSpecies {
        get {
            guard let raw = UserDefaults.standard.string(forKey: speciesDefaultsKey),
                  let parsed = PetSpecies(rawValue: raw) else {
                return .aviatorCat
            }
            return parsed
        }
        set {
            let previous = species
            UserDefaults.standard.set(newValue.rawValue, forKey: speciesDefaultsKey)
            guard previous != newValue else { return }
            let post = { NotificationCenter.default.post(name: speciesDidChange, object: newValue) }
            if Thread.isMainThread {
                post()
            } else {
                DispatchQueue.main.async(execute: post)
            }
        }
    }
}

enum PetVisualPose: String, CaseIterable, Hashable {
    // Lively idle habitat poses
    case idleStand
    case blink
    case walk
    case hop
    case doze
    case petted
    // StatusBus poses
    case working
    case waiting
    case done
    case error

    static func from(state: PilotState) -> PetVisualPose {
        switch state {
        case .idle: return .idleStand
        case .working: return .working
        case .waiting: return .waiting
        case .done: return .done
        case .error: return .error
        }
    }
}

enum PilotPetRenderer {
    static let maxFPS: Double = 12.0
    static let gridWidth = 16
    static let gridHeight = 16

    /// Strictly capped at <= 12 FPS for every pose.
    static func frameInterval(for pose: PetVisualPose) -> TimeInterval {
        let interval: TimeInterval
        switch pose {
        case .idleStand: interval = 0.50       // 2 FPS
        case .blink: interval = 0.35           // ~2.8 FPS
        case .doze: interval = 0.40            // 2.5 FPS
        case .waiting: interval = 0.25         // 4 FPS
        case .walk: interval = 1.0 / 6.0       // 6 FPS
        case .hop: interval = 1.0 / 6.0        // 6 FPS
        case .petted: interval = 1.0 / 6.0     // 6 FPS
        case .working: interval = 1.0 / 6.0    // 6 FPS
        case .done: interval = 1.0 / 6.0       // 6 FPS
        case .error: interval = 1.0 / 6.0      // 6 FPS
        }
        return max(interval, 1.0 / maxFPS)
    }

    static func frameInterval(for pose: PetVisualPose, species: PetSpecies) -> TimeInterval {
        if pose == .idleStand && (species.locomotion == .swim || species.locomotion == .fly) {
            return max(0.20, 1.0 / maxFPS) // 5 FPS smooth swimming/flying
        }
        return frameInterval(for: pose)
    }

    static func frameCount(for species: PetSpecies = PetPreferences.species, pose: PetVisualPose) -> Int {
        switch pose {
        case .idleStand:
            return (species.locomotion == .swim || species.locomotion == .fly) ? 4 : 2
        case .blink, .waiting:
            return 2
        case .hop, .doze, .error:
            return 3
        case .walk, .petted, .working, .done:
            return 4
        }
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
        case .idle: return NSColor(white: 0.90, alpha: 0.78)
        case .working: return NSColor(srgbRed: 0.70, green: 0.95, blue: 1.0, alpha: 1.0)
        case .waiting: return NSColor(srgbRed: 1.0, green: 0.88, blue: 0.20, alpha: 1.0)
        case .done: return NSColor(srgbRed: 0.55, green: 0.95, blue: 0.68, alpha: 1.0)
        case .error: return NSColor(srgbRed: 1.0, green: 0.50, blue: 0.45, alpha: 1.0)
        }
    }

    static func defaultLabel(for state: PilotState) -> String {
        switch state {
        case .idle: return ""
        case .working: return "WORK"
        case .waiting: return "WAIT"
        case .done: return "DONE"
        case .error: return "ERR"
        }
    }

    static func frames(for species: PetSpecies, pose: PetVisualPose) -> [[String]] {
        let kit = speciesKit(for: species)
        switch pose {
        case .idleStand:
            if species.locomotion == .swim || species.locomotion == .fly {
                return [kit.walkA, kit.stand, kit.walkB, kit.stand]
            }
            return [kit.stand, shiftDown(kit.stand, rows: 1)]
        case .blink:
            return [kit.blink, kit.stand]
        case .walk:
            return [kit.walkA, kit.stand, kit.walkB, kit.stand]
        case .hop:
            return [shiftDown(kit.stand, rows: 1), shiftUp(kit.happy, rows: 2), shiftUp(kit.happy, rows: 1)]
        case .doze:
            return [
                overlay(kit.doze, with: zzzOverlay0),
                overlay(shiftDown(kit.doze, rows: 1), with: zzzOverlay1),
                overlay(kit.doze, with: zzzOverlay2),
            ]
        case .petted:
            return [
                overlay(shiftUp(kit.happy, rows: 1), with: heartOverlay0),
                overlay(shiftUp(kit.happy, rows: 2), with: heartOverlay1),
                overlay(shiftUp(kit.happy, rows: 1), with: heartOverlay2),
                overlay(kit.happy, with: heartOverlay1),
            ]
        case .working:
            return [
                kit.workA,
                kit.workB,
                shiftDown(kit.workA, rows: 1),
                kit.workB,
            ]
        case .waiting:
            return [
                overlay(kit.stand, with: waitingOverlay0),
                overlay(shiftUp(kit.stand, rows: 1), with: waitingOverlay1),
            ]
        case .done:
            return [
                overlay(kit.happy, with: starOverlay0),
                overlay(shiftUp(kit.happy, rows: 1), with: starOverlay1),
                overlay(kit.happy, with: starOverlay2),
                overlay(shiftDown(kit.happy, rows: 1), with: starOverlay1),
            ]
        case .error:
            return [
                overlay(kit.blink, with: errorOverlay0),
                overlay(kit.stand, with: errorOverlay1),
                overlay(kit.blink, with: errorOverlay2),
            ]
        }
    }

    private struct ImageCacheKey: Hashable {
        let species: PetSpecies
        let pose: PetVisualPose
        let frame: Int
    }

    private struct PreviewCacheKey: Hashable {
        let species: PetSpecies
        let width: Int
        let height: Int
    }

    private static let cacheLock = NSLock()
    private static var imageCache: [ImageCacheKey: CGImage] = [:]
    private static var previewCache: [PreviewCacheKey: NSImage] = [:]

    static func cgImage(species: PetSpecies, pose: PetVisualPose, frame: Int) -> CGImage {
        let count = frameCount(for: species, pose: pose)
        let index = ((frame % count) + count) % count
        let key = ImageCacheKey(species: species, pose: pose, frame: index)

        cacheLock.lock()
        if let cached = imageCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let poseFrames = frames(for: species, pose: pose)
        let image = rasterize(matrix: poseFrames[index])

        cacheLock.lock()
        imageCache[key] = image
        cacheLock.unlock()
        return image
    }

    static func previewImage(species: PetSpecies, size: NSSize = NSSize(width: 24, height: 24)) -> NSImage {
        let key = PreviewCacheKey(species: species, width: Int(size.width.rounded()), height: Int(size.height.rounded()))
        cacheLock.lock()
        if let cached = previewCache[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let cg = cgImage(species: species, pose: .idleStand, frame: 0)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            ctx.interpolationQuality = .none
            ctx.setShouldAntialias(false)
            ctx.draw(cg, in: rect)
            ctx.restoreGState()
            return true
        }
        image.isTemplate = false

        cacheLock.lock()
        previewCache[key] = image
        cacheLock.unlock()
        return image
    }

    static func draw(
        species: PetSpecies,
        pose: PetVisualPose,
        frame: Int,
        facingLeft: Bool = false,
        in context: CGContext,
        rect: CGRect
    ) {
        let image = cgImage(species: species, pose: pose, frame: frame)
        context.saveGState()
        context.interpolationQuality = .none
        context.setShouldAntialias(false)
        if facingLeft {
            context.translateBy(x: rect.minX + rect.maxX, y: 0)
            context.scaleBy(x: -1, y: 1)
        }
        context.draw(image, in: rect)
        context.restoreGState()
    }

    // MARK: - Matrix Composition Helpers

    private static let emptyRow = String(repeating: ".", count: gridWidth)

    private static func shiftDown(_ matrix: [String], rows: Int) -> [String] {
        guard rows > 0 else { return matrix }
        let pad = Array(repeating: emptyRow, count: min(rows, gridHeight))
        return Array((pad + matrix).prefix(gridHeight))
    }

    private static func shiftUp(_ matrix: [String], rows: Int) -> [String] {
        guard rows > 0 else { return matrix }
        let drop = min(rows, matrix.count)
        let pad = Array(repeating: emptyRow, count: drop)
        return Array((Array(matrix.dropFirst(drop)) + pad).prefix(gridHeight))
    }

    private static func overlay(_ base: [String], with top: [String]) -> [String] {
        var result = base
        let rowCount = min(result.count, top.count)
        for row in 0 ..< rowCount {
            let b = Array(result[row])
            let t = Array(top[row])
            var out = b
            for col in 0 ..< min(b.count, t.count) where t[col] != "." {
                out[col] = t[col]
            }
            result[row] = String(out)
        }
        return result
    }

    // MARK: - Palette & Rasterization

    private static let palette: [Character: UInt32] = [
        ".": 0x00000000, // transparent
        "k": 0x1F1814FF, // dark outline / eye
        "w": 0xFFFFFFFF, // white glint / highlight
        // Aviator Cat
        "h": 0x6E4223FF, // leather helmet dark
        "H": 0x9E6538FF, // leather helmet light
        "g": 0xC8D0DBFF, // goggle rim
        "l": 0x2C3F59FF, // goggle lens
        "c": 0x42DCFFFF, // active cyan lens / visor
        "f": 0xEBB87AFF, // cat warm fur
        "d": 0xC68C4AFF, // cat fur shade
        "e": 0xF09EA6FF, // ear inner pink
        "p": 0xE87A88FF, // nose pink
        "o": 0xEE7220FF, // scarf orange
        "O": 0xFFAC42FF, // scarf highlight
        "b": 0x395070FF, // suit navy
        // Pixel Shiba
        "a": 0xE88F38FF, // shiba ginger fur
        "A": 0xBD671EFF, // shiba dark ginger
        "u": 0xFFF3DEFF, // shiba cream face/belly
        "v": 0xE04438FF, // shiba red bandana
        // Little Penguin
        "n": 0x24344DFF, // penguin dark navy
        "N": 0x445C80FF, // penguin highlight
        "t": 0xF7B024FF, // beak & feet gold
        "q": 0x3AB4E6FF, // scarf ice blue
        // Mini Bot
        "x": 0x8C99ACFF, // metal body
        "X": 0xC8D2E0FF, // metal highlight
        "z": 0x2C3647FF, // visor dark
        "G": 0x4BE890FF, // green happy LED
        // Koi Fish (Kohaku)
        "R": 0xF24C27FF, // vermilion koi red-orange
        "K": 0xC73218FF, // deep koi scarlet
        "W": 0xFFF9F0FF, // pearl white scales
        "S": 0xD7E3EEFF, // translucent silver fin
        "B": 0x6FD8FFFF, // cyan water bubble/splash
        // Eagle (Bald Eagle)
        "E": 0x5A3A22FF, // rich brown feathers
        "D": 0x3A2314FF, // dark wingtip shadow
        "L": 0x8C5E38FF, // warm feather highlight
        "Y": 0xFFBE2EFF, // golden hooked beak & talons
        // Overlays & effects
        "y": 0xFFD400FF, // waiting yellow
        "r": 0xFF3B30FF, // error red
        "s": 0xFFE66DFF, // gold star
        "m": 0x8F96A3FF, // smoke dark
        "M": 0xD2D8E2FF, // smoke light
        "j": 0x465266FF, // keyboard / console base
        "J": 0x7CF5A8FF, // active key LED
        "Z": 0x9CC8FFFF, // doze zZ bubble
        "P": 0xFF5C8AFF, // petting heart pink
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

    // MARK: - Species Base Sprite Kits (16×16)

    private struct SpeciesKit {
        let stand: [String]
        let blink: [String]
        let walkA: [String]
        let walkB: [String]
        let happy: [String]
        let doze: [String]
        let workA: [String]
        let workB: [String]
    }

    private static func speciesKit(for species: PetSpecies) -> SpeciesKit {
        switch species {
        case .aviatorCat: return aviatorCatKit
        case .shiba: return shibaKit
        case .penguin: return penguinKit
        case .miniBot: return miniBotKit
        case .koi: return koiKit
        case .eagle: return eagleKit
        }
    }

    // 1. Aviator Cat (classic upright pose)
    private static let aviatorCatKit = SpeciesKit(
        stand: [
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
        blink: [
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
        walkA: [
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
            "..oOOboooobO....",
            ".ff.bbbbbbbb.ff.",
            "....bbbbbbbb....",
            "..dd........dd..",
        ],
        walkB: [
            "................",
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHgglwwgglwwggHh",
            "hHgglllgglllggHh",
            "hhgHggggggggHghh",
            ".hfffkffffkfffh.",
            ".hfffffppfffffh.",
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOOo..",
            "..ffbbbbbbbbff..",
            "....bb....bb....",
            "....dd....dd....",
        ],
        happy: [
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
            ".hdfdffffffdfdh.",
            "..hhoOOOOOOohh..",
            "...oOboooobOo...",
            "....bbbbbbbb....",
            "....bbbbbbbb....",
            "....dd....dd....",
        ],
        doze: [
            "................",
            "................",
            "................",
            "..hh........hh..",
            ".hHeh..hh..heHh.",
            ".hHhhhhhhhhhhHh.",
            "hhHHggggggggHHhh",
            "hHgglllgglllggHh",
            "hhgHggggggggHghh",
            ".hfHffffffffHfh.",
            ".hffkkffffkkffh.",
            ".hfffffppfffffh.",
            "..hhoOOOOOOohh..",
            "..ffbbbbbbbbff..",
            "..ddbbbbbbbbdd..",
            "................",
        ],
        workA: [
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
        workB: [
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
        ]
    )

    // 2. Pixel Shiba Inu (4-legged quadruped facing right)
    private static let shibaKit = SpeciesKit(
        stand: [
            "................",
            ".........AA..AA.",
            "........AaeAAeaA",
            "........AaaaaaaA",
            ".AA.....Aaaaaaaa",
            "AauA....Aaaakaaa",
            "AaaA....Aaauuuuk",
            ".AAa...vvuuuuuu.",
            "..aaavvvvvaauuu.",
            "..aaaaaaaaaaauu.",
            "..aaaaaaaaaaauu.",
            "...aaauuuuuuauu.",
            "...aaauuuuuuaaa.",
            "...aa.aa..aa.aa.",
            "...uu.uu..uu.uu.",
            "...uu.uu..uu.uu.",
        ],
        blink: [
            "................",
            ".........AA..AA.",
            "........AaeAAeaA",
            "........AaaaaaaA",
            ".AA.....Aaaaaaaa",
            "AauA....Aaakkaaa",
            "AaaA....Aaauuuuk",
            ".AAa...vvuuuuuu.",
            "..aaavvvvvaauuu.",
            "..aaaaaaaaaaauu.",
            "..aaaaaaaaaaauu.",
            "...aaauuuuuuauu.",
            "...aaauuuuuuaaa.",
            "...aa.aa..aa.aa.",
            "...uu.uu..uu.uu.",
            "...uu.uu..uu.uu.",
        ],
        walkA: [
            "................",
            ".........AA..AA.",
            "........AaeAAeaA",
            "AA......AaaaaaaA",
            "AauA....Aaaaaaaa",
            "AaaA....Aaaakaaa",
            ".AAa....Aaauuuuk",
            "..aa...vvuuuuuu.",
            "..aaavvvvvaauuu.",
            "..aaaaaaaaaaauu.",
            "..aaaaaaaaaaauu.",
            "...aaauuuuuuauu.",
            "...aaauuuuuuaaa.",
            "..aa..aa..aa..aa",
            ".uu...uu..uu..uu",
            ".uu.......uu....",
        ],
        walkB: [
            "................",
            "................",
            ".........AA..AA.",
            "........AaeAAeaA",
            "........AaaaaaaA",
            ".AA.....Aaaaaaaa",
            "AauA....Aaaakaaa",
            "AaaA....Aaauuuuk",
            ".AAa...vvuuuuuu.",
            "..aaavvvvvaauuu.",
            "..aaaaaaaaaaauu.",
            "...aaauuuuuuauu.",
            "...aaauuuuuuaaa.",
            "....aa.aa.aa.aa.",
            "....uu.uu.uu.uu.",
            ".......uu....uu.",
        ],
        happy: [
            ".........AA..AA.",
            "........AaeAAeaA",
            "AA......AaaaaaaA",
            "AauA....Aaaaaaaa",
            "AaaA....Aaaakaaa",
            ".AAa....Aaauuuuk",
            "..aa...vvuuuuuu.",
            "..aaavvvvvaauuu.",
            "..aaaaaaaaaaauu.",
            "...aaauuuuuuauu.",
            "...aaauuuuuuaaa.",
            "..aa.aa....aa.aa",
            ".uu..uu....uu..u",
            "................",
            "................",
            "................",
        ],
        doze: [
            "................",
            "................",
            "................",
            "................",
            "................",
            "................",
            ".........AA..AA.",
            "........AaeAAeaA",
            "........AaaaaaaA",
            ".AA.....Aaaaaaaa",
            "AauA....Aaakkaaa",
            "AaaAaaavvauuuuuk",
            ".AAaaavvvvaauuu.",
            "..aaaaaaaaaaauu.",
            "..uuuauuuuuuuuu.",
            "................",
        ],
        workA: [
            "................",
            ".........AA..AA.",
            "........AaeAAeaA",
            "........AaaaaaaA",
            ".AA.....Aaaaaaaa",
            "AauA....Aaaakaaa",
            "AaaA....Aaauuuuk",
            ".AAa...vvuuuuuu.",
            "..aaavvvvvaauuu.",
            "..aaaaaaaaaaauu.",
            "..aaaaaaaaaaauu.",
            "...aaauuuuuuauu.",
            "...aaauuuuuu..aa",
            "...uu.uu..uujjjj",
            "...uu.uu.jjJJjjj",
            ".........jjjjjjj",
        ],
        workB: [
            "................",
            ".........AA..AA.",
            "........AaeAAeaA",
            "........AaaaaaaA",
            ".AA.....Aaaaaaaa",
            "AauA....Aaaakaaa",
            "AaaA....Aaauuuuk",
            ".AAa...vvuuuuuu.",
            "..aaavvvvvaauuu.",
            "..aaaaaaaaaaauu.",
            "..aaaaaaaaaaauu.",
            "...aaauuuuuuauu.",
            "...aaauuuuu.aa..",
            "...uu.uu...uujjj",
            "...uu.uu.jjjjJJj",
            ".........jjjjjjj",
        ]
    )

    // 3. Little Penguin
    private static let penguinKit = SpeciesKit(
        stand: [
            "................",
            "....nnnnnnnn....",
            "...nNNnnnnNNn...",
            "..nNnnnnnnnnNn..",
            "..nnwwnnnnwwnn..",
            "..nnwknnnnwknn..",
            "..nnwwttttwwnn..",
            "..nnnnttttnnnn..",
            "..qqqqqqqqqqqq..",
            ".nnqqwwwwwwqqnn.",
            ".nnnwwwwwwwwnnn.",
            ".nnnwwwwwwwwnnn.",
            "..nnwwwwwwwwnn..",
            "...nnnnnnnnnn...",
            "...ttt....ttt...",
            "................",
        ],
        blink: [
            "................",
            "....nnnnnnnn....",
            "...nNNnnnnNNn...",
            "..nNnnnnnnnnNn..",
            "..nnwwnnnnwwnn..",
            "..nnkknnnnkknn..",
            "..nnwwttttwwnn..",
            "..nnnnttttnnnn..",
            "..qqqqqqqqqqqq..",
            ".nnqqwwwwwwqqnn.",
            ".nnnwwwwwwwwnnn.",
            ".nnnwwwwwwwwnnn.",
            "..nnwwwwwwwwnn..",
            "...nnnnnnnnnn...",
            "...ttt....ttt...",
            "................",
        ],
        walkA: [
            "................",
            "....nnnnnnnn....",
            "...nNNnnnnNNn...",
            "..nNnnnnnnnnNn..",
            "..nnwwnnnnwwnn..",
            "..nnwknnnnwknn..",
            "..nnwwttttwwnn..",
            "..nnnnttttnnnn..",
            "..qqqqqqqqqqqq..",
            "nnnqqwwwwwwqqn..",
            "nn.nwwwwwwwwnn..",
            "...nwwwwwwwwnn..",
            "..nnwwwwwwwwnn..",
            "...nnnnnnnnnn...",
            "..ttt......ttt..",
            "................",
        ],
        walkB: [
            "................",
            "................",
            "....nnnnnnnn....",
            "...nNNnnnnNNn...",
            "..nNnnnnnnnnNn..",
            "..nnwwnnnnwwnn..",
            "..nnwknnnnwknn..",
            "..nnwwttttwwnn..",
            "..qqqqqqqqqqqq..",
            "..nqqwwwwwwqqnnn",
            "..nnwwwwwwwwn.nn",
            "..nnwwwwwwwwn...",
            "..nnwwwwwwwwnn..",
            "...nnnnnnnnnn...",
            "....ttt..ttt....",
            "................",
        ],
        happy: [
            "....nnnnnnnn....",
            "...nNNnnnnNNn...",
            "..nNnnnnnnnnNn..",
            "..nnwwnnnnwwnn..",
            "..nnwknnnnwknn..",
            "..nnwwttttwwnn..",
            "nn.nnnttttnnn.nn",
            "nnnqqqqqqqqqqnnn",
            "..nqqwwwwwwqqn..",
            "...nwwwwwwwwn...",
            "...nwwwwwwwwn...",
            "...nwwwwwwwwn...",
            "...nnnnnnnnnn...",
            "....ttt..ttt....",
            "................",
            "................",
        ],
        doze: [
            "................",
            "................",
            "................",
            "....nnnnnnnn....",
            "...nNNnnnnNNn...",
            "..nNnnnnnnnnNn..",
            "..nnkknnnnkknn..",
            "..nnwwttttwwnn..",
            "..qqqqqqqqqqqq..",
            ".nnnwwwwwwwwnnn.",
            ".nnnwwwwwwwwnnn.",
            ".nnnwwwwwwwwnnn.",
            "..nnwwwwwwwwnn..",
            "..tttnnnnnnttt..",
            "................",
            "................",
        ],
        workA: [
            "................",
            "....nnnnnnnn....",
            "...nNNnnnnNNn...",
            "..nNnnnnnnnnNn..",
            "..nnccnnnnccnn..",
            "..nncwnnnncwnn..",
            "..nnwwttttwwnn..",
            "..qqqqqqqqqqqq..",
            ".nnqqwwwwwwqqnn.",
            ".nnnwwwwwwwwnnn.",
            "..nnwwwwwwwwnn..",
            "..nnwwwwwwww.n..",
            "..nn.nnnnnn.....",
            ".jjJJjjjjjjjjjj.",
            ".jjjjjjjjjjjjjj.",
            "................",
        ],
        workB: [
            "................",
            "....nnnnnnnn....",
            "...nNNnnnnNNn...",
            "..nNnnnnnnnnNn..",
            "..nnccnnnnccnn..",
            "..nncwnnnncwnn..",
            "..nnwwttttwwnn..",
            "..qqqqqqqqqqqq..",
            ".nnqqwwwwwwqqnn.",
            ".nnnwwwwwwwwnnn.",
            "..nnwwwwwwwwnn..",
            "..n.wwwwwwwwnn..",
            ".....nnnnnn.nn..",
            ".jjjjjjjjjjJJjj.",
            ".jjjjjjjjjjjjjj.",
            "................",
        ]
    )

    // 4. Mini Bot
    private static let miniBotKit = SpeciesKit(
        stand: [
            ".......cc.......",
            ".......xx.......",
            "..XXXXXXXXXXXX..",
            ".XxxxxxxxxxxxxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzcczzzzcczxX.",
            ".XxzcczzzzcczxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxxxxxxxxxxxxX.",
            "...zzXXXXXXzz...",
            "..xxXxxGGxxXxx..",
            "..xxXxxxxxxXxx..",
            "..xxXxxxxxxXxx..",
            "....XXXXXXXX....",
            "....zz....zz....",
            "...xxx....xxx...",
        ],
        blink: [
            ".......cc.......",
            ".......xx.......",
            "..XXXXXXXXXXXX..",
            ".XxxxxxxxxxxxxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzcczzzzcczxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxxxxxxxxxxxxX.",
            "...zzXXXXXXzz...",
            "..xxXxxGGxxXxx..",
            "..xxXxxxxxxXxx..",
            "..xxXxxxxxxXxx..",
            "....XXXXXXXX....",
            "....zz....zz....",
            "...xxx....xxx...",
        ],
        walkA: [
            ".......cc.......",
            ".......xx.......",
            "..XXXXXXXXXXXX..",
            ".XxxxxxxxxxxxxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzcczzzzcczxX.",
            ".XxzcczzzzcczxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxxxxxxxxxxxxX.",
            "...zzXXXXXXzz...",
            ".xx.XxxGGxxX.xx.",
            ".xx.XxxxxxxX....",
            "....XxxxxxxX....",
            "....XXXXXXXX....",
            "...zz......zz...",
            "..xxx......xxx..",
        ],
        walkB: [
            "................",
            ".......cc.......",
            ".......xx.......",
            "..XXXXXXXXXXXX..",
            ".XxxxxxxxxxxxxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzcczzzzcczxX.",
            ".XxzcczzzzcczxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxxxxxxxxxxxxX.",
            "...zzXXXXXXzz...",
            "..xxXxxGGxxXxx..",
            "....XxxxxxxX.xx.",
            "....XXXXXXXX....",
            ".....zz..zz.....",
            "....xxx..xxx....",
        ],
        happy: [
            ".......GG.......",
            ".......xx.......",
            "..XXXXXXXXXXXX..",
            ".XxxxxxxxxxxxxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzGGzzzzGGzxX.",
            "xxXzGzzzzzzGzxX.",
            "xxXzzzzzzzzzzXxx",
            ".XxxxxxxxxxxxxX.",
            "...zzXXXXXXzz...",
            "....XxxGGxxX....",
            "....XxxxxxxX....",
            "....XxxxxxxX....",
            "....XXXXXXXX....",
            "....zz....zz....",
            "....xxx..xxx....",
        ],
        doze: [
            "................",
            "................",
            ".......zz.......",
            ".......xx.......",
            "..XXXXXXXXXXXX..",
            ".XxxxxxxxxxxxxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzxxzzzzxxzxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxxxxxxxxxxxxX.",
            "...zzXXXXXXzz...",
            "..xxXxxxxxxXxx..",
            "..zzXXXXXXXXzz..",
            "................",
            "................",
        ],
        workA: [
            ".......GG.......",
            ".......xx.......",
            "..XXXXXXXXXXXX..",
            ".XxxxxxxxxxxxxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzcccczzzzzxX.",
            ".XxzccwczzzzzxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxxxxxxxxxxxxX.",
            "...zzXXXXXXzz...",
            "..xxXxxGGxxXxx..",
            "..xxXxxxxxxX.x..",
            "..xx.XXXXXX.....",
            ".jjJJjjjjjjjjjj.",
            ".jjjjjjjjjjjjjj.",
            "................",
        ],
        workB: [
            ".......cc.......",
            ".......xx.......",
            "..XXXXXXXXXXXX..",
            ".XxxxxxxxxxxxxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxzzzzzcccczxX.",
            ".XxzzzzzccwczxX.",
            ".XxzzzzzzzzzzxX.",
            ".XxxxxxxxxxxxxX.",
            "...zzXXXXXXzz...",
            "..xxXxxGGxxXxx..",
            "...x.XxxxxxxXxx.",
            ".....XXXXXX.xx..",
            ".jjjjjjjjjjJJjj.",
            ".jjjjjjjjjjjjjj.",
            "................",
        ]
    )

    // 5. Koi Fish (Kohaku, swimming right)
    private static let koiKit = SpeciesKit(
        stand: [
            "................",
            "................",
            "..B.............",
            ".......SSSS.....",
            ".KK....SWWS.....",
            "KRRK..WWRRWW....",
            ".KRRWWRRRWWRWW..",
            "..KRWWWRRWWkWWW.",
            ".KRRWWRRWWWWWWw.",
            "KRRK..WWRRWWW...",
            ".KK....SSWWSS...",
            "........SSSS....",
            "................",
            "................",
            "................",
            "................",
        ],
        blink: [
            "................",
            "................",
            "...B............",
            ".......SSSS.....",
            ".KK....SWWS.....",
            "KRRK..WWRRWW....",
            ".KRRWWRRRWWRWW..",
            "..KRWWWRRWWwWWW.",
            ".KRRWWRRWWkkWWw.",
            "KRRK..WWRRWWW...",
            ".KK....SSWWSS...",
            "........SSSS....",
            "................",
            "................",
            "................",
            "................",
        ],
        walkA: [
            "................",
            ".KK.............",
            "KRRK....SSSS....",
            ".KRR...SWWWS.B..",
            "..KRWWRRRRWWR...",
            "...WWWRRWWWRWW..",
            "..WWRRWWWWWkWWW.",
            "..WWRRWWWWWWWWw.",
            "...SSWWRRWWWW...",
            ".....SSSWWSS....",
            ".......SSSS.....",
            "................",
            "................",
            "................",
            "................",
            "................",
        ],
        walkB: [
            "................",
            "................",
            "................",
            ".......SSSS.....",
            ".B....SWWWS.....",
            "...WWRRRRWWWR...",
            "..WWWRRWWWRRWW..",
            ".WWRRWWWWWWkWWW.",
            ".KRWWRRWWWWWWWw.",
            "KRRK.WWRRWWWW...",
            ".KK...SSWWSS....",
            ".......SSSS.....",
            "................",
            "................",
            "................",
            "................",
        ],
        happy: [
            "...B...w..B.....",
            "......SSSS......",
            ".KK...SWWS...w..",
            "KRRK.WWRRWW.....",
            ".KRRWWRRRWWRWW..",
            "..KRWWWRRWWkWWW.",
            ".KRRWWRRWWWWWWw.",
            "KRRK..WWRRWWW...",
            ".KK...SSWWSS.B..",
            "..B...SSSS......",
            "................",
            "................",
            "................",
            "................",
            "................",
            "................",
        ],
        doze: [
            "................",
            "................",
            "................",
            "................",
            "................",
            ".......SSSS.....",
            ".KK....SWWS.....",
            "KRRK..WWRRWW....",
            ".KRRWWRRRWWRWW..",
            "..KRWWWRRWWwWWW.",
            ".KRRWWRRWWkkWWw.",
            "KRRK..WWRRWWW...",
            ".KK....SSWWSS...",
            "........SSSS....",
            "................",
            "................",
        ],
        workA: [
            "................",
            "....B...........",
            ".......SSSS.....",
            ".KK...SWWWS.....",
            "KRRK..WWRRWW..c.",
            "cKRRWWRRRWWRWW..",
            "..KRWWWRRWWkWWW.",
            "B.KRWWRRWWWWWWw.",
            "KRRK..WWRRWWW.c.",
            ".KK...SSWWSS....",
            ".......SSSS.....",
            "................",
            "................",
            "................",
            "................",
            "................",
        ],
        workB: [
            "................",
            "................",
            "...B...SSSS.....",
            ".KK...SWWWS...B.",
            "KRRK..WWRRWW....",
            ".KRRWWRRRWWRWWc.",
            "B.KRWWWRRWWkWWW.",
            "..KRWWRRWWWWWWw.",
            "cKRK..WWRRWWW...",
            ".KK...SSWWSS..B.",
            ".......SSSS.....",
            "................",
            "................",
            "................",
            "................",
            "................",
        ]
    )

    // 6. Eagle (Bald Eagle, flying right)
    private static let eagleKit = SpeciesKit(
        stand: [
            "................",
            "................",
            "..DD............",
            "..DEED..........",
            "...DEELD..WWW...",
            "....DEELWWkWWY..",
            "W...DEEEWWWWWY..",
            "WW.DEEEELLWW....",
            ".WWEEEEEDDD.....",
            ".WWWW.YY.DD.....",
            "WW.....YY.......",
            "................",
            "................",
            "................",
            "................",
            "................",
        ],
        blink: [
            "................",
            "................",
            "..DD............",
            "..DEED..........",
            "...DEELD..WWW...",
            "....DEELWWwWWY..",
            "W...DEEEWWkkWY..",
            "WW.DEEEELLWW....",
            ".WWEEEEEDDD.....",
            ".WWWW.YY.DD.....",
            "WW.....YY.......",
            "................",
            "................",
            "................",
            "................",
            "................",
        ],
        walkA: [
            "..DD............",
            ".DEED...........",
            ".DEEED..........",
            "..DEELD...WWW...",
            "...DEELDWWkWWY..",
            "W...DEEEWWWWWY..",
            "WW.DEEEELLWW....",
            ".WWEEEEEEE......",
            ".WWWW.YY........",
            "WW.....YY.......",
            "................",
            "................",
            "................",
            "................",
            "................",
            "................",
        ],
        walkB: [
            "................",
            "................",
            "................",
            "..........WWW...",
            "........WWkWWY..",
            "W..EEEEWWWWWWY..",
            "WWDEEEELLLWW....",
            ".WWEEEEEDDD.....",
            ".WWWDDEEDDD.....",
            "WW..DEEDD.Y.....",
            "...DD..DD..Y....",
            "..DD............",
            "................",
            "................",
            "................",
            "................",
        ],
        happy: [
            ".DD.............",
            "DEED.......DD...",
            ".DEELD...DEED...",
            "..DEELD..DEWW...",
            "...DEELWWkWWWY..",
            "W..DEEEEWWWWWY..",
            "WW.DEEEELLWW....",
            ".WWEEEEEEE......",
            ".WWWW.YY........",
            "WW.....YY.......",
            "................",
            "................",
            "................",
            "................",
            "................",
            "................",
        ],
        doze: [
            "................",
            "................",
            "................",
            "................",
            "................",
            "..DD............",
            "..DEED....WWW...",
            "...DEELDWWwWWY..",
            "W..DEEEEWWkkWY..",
            "WWDEEEEELLWW....",
            ".WWEEEEEDDD.....",
            ".WWWW.YY.DD.....",
            "WW.....YY.......",
            "................",
            "................",
            "................",
        ],
        workA: [
            "..DD............",
            ".DEED.....B.....",
            ".DEEED..........",
            "..DEELD...WWW...",
            "c..DEELDWWkWWY..",
            "W...DEEEWWWWWY..",
            "WW.DEEEELLWW.c..",
            ".WWEEEEEEE......",
            "BWWWW.YY........",
            "WW.....YY.......",
            "................",
            "................",
            "................",
            "................",
            "................",
            "................",
        ],
        workB: [
            "................",
            "................",
            "c...............",
            "..........WWW...",
            "B.......WWkWWY..",
            "W..EEEEWWWWWWY..",
            "WWDEEEELLLWW..B.",
            ".WWEEEEEDDD.....",
            ".WWWDDEEDDD..c..",
            "WW..DEEDD.Y.....",
            "...DD..DD..Y....",
            "..DD............",
            "................",
            "................",
            "................",
            "................",
        ]
    )

    // MARK: - Pixel Overlays (top-aligned rows; omitted trailing rows are transparent)

    private static let zzzOverlay0: [String] = [
        "...........ZZZ..",
        "............Z...",
        "...........ZZZ..",
    ]

    private static let zzzOverlay1: [String] = [
        "............ZZZ.",
        ".............Z..",
        "............ZZZ.",
        ".........ZZ.....",
        "..........ZZ....",
    ]

    private static let zzzOverlay2: [String] = [
        "..........ZZ....",
        "...........ZZ...",
        "................",
        ".............ZZZ",
        "..............Z.",
        ".............ZZZ",
    ]

    private static let heartOverlay0: [String] = [
        "......P.P.......",
        ".....PPPPP......",
        "......PPP.......",
        ".......P........",
    ]

    private static let heartOverlay1: [String] = [
        ".P.P.......P.P..",
        "PPPPP.....PPPPP.",
        ".PPP.......PPP..",
        "..P.........P...",
    ]

    private static let heartOverlay2: [String] = [
        ".....PP.PP......",
        "....PPwPPP......",
        ".....PPPP.......",
        "......PP........",
    ]

    private static let waitingOverlay0: [String] = [
        "...........kyyk.",
        "...........kyyk.",
        "...........kyyk.",
        "...........kyyk.",
        "...........k..k.",
        "...........kyyk.",
        "...........kyyk.",
        "...........kkkk.",
    ]

    private static let waitingOverlay1: [String] = [
        "...........kyyk.",
        "...........kyyk.",
        "...........kyyk.",
        "...........k..k.",
        "...........kyyk.",
        "...........kyyk.",
        "...........kkkk.",
    ]

    private static let starOverlay0: [String] = [
        ".s............s.",
        "sss..........sss",
        ".s............s.",
    ]

    private static let starOverlay1: [String] = [
        "..w..........w..",
        "................",
        "s..............s",
    ]

    private static let starOverlay2: [String] = [
        "s..............s",
        ".s............s.",
        "................",
        "..s..........s..",
    ]

    private static let errorOverlay0: [String] = [
        ".mM........krrk.",
        "mM.........krrk.",
        "...........krrk.",
        "...........k..k.",
        "...........krrk.",
        "...........krrk.",
        "...........kkkk.",
    ]

    private static let errorOverlay1: [String] = [
        "M.m.M......krrk.",
        ".m.........krrk.",
        "...........k..k.",
        "...........krrk.",
        "...........krrk.",
        "...........kkkk.",
    ]

    private static let errorOverlay2: [String] = [
        "..mM..M....krrk.",
        ".mM........krrk.",
        "...........krrk.",
        "...........k..k.",
        "...........krrk.",
        "...........krrk.",
        "...........kkkk.",
    ]
}
