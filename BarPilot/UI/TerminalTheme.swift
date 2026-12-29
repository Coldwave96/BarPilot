//
//  TerminalTheme.swift
//  BarPilot
//
//  Shared Terminal / CLI aesthetic tokens and reusable SwiftUI chrome components
//  (#0D1117 canvas, #161B22 panels, #30363D 1px borders, #3FB950 phosphor green,
//  #D29922 amber accents, monospace typography, subtle scanline overlay).
//

import AppKit
import SwiftUI

enum TerminalTheme {
    // MARK: NSColor tokens

    static let nsCanvas = NSColor(srgbRed: 0x0D / 255.0, green: 0x11 / 255.0, blue: 0x17 / 255.0, alpha: 1.0)
    static let nsSurface = NSColor(srgbRed: 0x16 / 255.0, green: 0x1B / 255.0, blue: 0x22 / 255.0, alpha: 1.0)
    static let nsInputSurface = NSColor(srgbRed: 0x09 / 255.0, green: 0x0D / 255.0, blue: 0x13 / 255.0, alpha: 1.0)
    static let nsBorder = NSColor(srgbRed: 0x30 / 255.0, green: 0x36 / 255.0, blue: 0x3D / 255.0, alpha: 1.0)

    static let nsGreen = NSColor(srgbRed: 0x3F / 255.0, green: 0xB9 / 255.0, blue: 0x50 / 255.0, alpha: 1.0)
    static let nsAmber = NSColor(srgbRed: 0xD2 / 255.0, green: 0x99 / 255.0, blue: 0x22 / 255.0, alpha: 1.0)
    static let nsCyan = NSColor(srgbRed: 0x58 / 255.0, green: 0xA6 / 255.0, blue: 0xFF / 255.0, alpha: 1.0)
    static let nsRed = NSColor(srgbRed: 0xF8 / 255.0, green: 0x51 / 255.0, blue: 0x49 / 255.0, alpha: 1.0)

    static let nsTextPrimary = NSColor(srgbRed: 0xE6 / 255.0, green: 0xED / 255.0, blue: 0xF3 / 255.0, alpha: 1.0)
    static let nsTextSecondary = NSColor(srgbRed: 0x8B / 255.0, green: 0x94 / 255.0, blue: 0x9E / 255.0, alpha: 1.0)
    static let nsTextMuted = NSColor(srgbRed: 0x6E / 255.0, green: 0x76 / 255.0, blue: 0x81 / 255.0, alpha: 1.0)

    static let nsDotRed = NSColor(srgbRed: 0xFF / 255.0, green: 0x5F / 255.0, blue: 0x56 / 255.0, alpha: 1.0)
    static let nsDotYellow = NSColor(srgbRed: 0xFF / 255.0, green: 0xBD / 255.0, blue: 0x2E / 255.0, alpha: 1.0)
    static let nsDotGreen = NSColor(srgbRed: 0x27 / 255.0, green: 0xC9 / 255.0, blue: 0x3F / 255.0, alpha: 1.0)

    // MARK: SwiftUI Color tokens

    static let canvas = Color(nsCanvas)
    static let surface = Color(nsSurface)
    static let inputSurface = Color(nsInputSurface)
    static let border = Color(nsBorder)

    static let green = Color(nsGreen)
    static let amber = Color(nsAmber)
    static let cyan = Color(nsCyan)
    static let red = Color(nsRed)

    static let textPrimary = Color(nsTextPrimary)
    static let textSecondary = Color(nsTextSecondary)
    static let textMuted = Color(nsTextMuted)

    static func monoFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

struct TerminalScanlineOverlay: View {
    var body: some View {
        Canvas { context, size in
            var path = Path()
            var y: CGFloat = 0
            while y < size.height {
                path.addRect(CGRect(x: 0, y: y, width: size.width, height: 1))
                y += 3
            }
            context.fill(path, with: .color(Color.white.opacity(0.025)))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct TerminalPanel<Content: View>: View {
    let title: String
    var accent: Color = TerminalTheme.green
    var subtitle: String? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text(verbatim: "$")
                    .font(TerminalTheme.font(size: 12, weight: .bold))
                    .foregroundColor(accent)
                Text(verbatim: title)
                    .font(TerminalTheme.font(size: 12.5, weight: .semibold))
                    .foregroundColor(TerminalTheme.textPrimary)
                if let subtitle, !subtitle.isEmpty {
                    Spacer()
                    Text(verbatim: subtitle)
                        .font(TerminalTheme.font(size: 10.5))
                        .foregroundColor(TerminalTheme.amber)
                }
            }
            .padding(.bottom, 6)
            .overlay(
                Rectangle()
                    .fill(TerminalTheme.border)
                    .frame(height: 1),
                alignment: .bottom
            )

            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TerminalTheme.surface)
        .cornerRadius(6)
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .stroke(TerminalTheme.border, lineWidth: 1)
        )
    }
}

struct TerminalButtonStyle: ButtonStyle {
    enum Variant {
        case standard
        case primary
        case amber
        case destructive
    }

    @Environment(\.isEnabled) private var isEnabled
    var variant: Variant = .standard

    func makeBody(configuration: Configuration) -> some View {
        let fg: Color
        let border: Color
        let bg: Color
        switch variant {
        case .standard:
            fg = TerminalTheme.textPrimary
            border = TerminalTheme.border
            bg = configuration.isPressed ? TerminalTheme.border.opacity(0.6) : TerminalTheme.inputSurface
        case .primary:
            fg = TerminalTheme.green
            border = TerminalTheme.green.opacity(configuration.isPressed ? 1.0 : 0.75)
            bg = TerminalTheme.green.opacity(configuration.isPressed ? 0.22 : 0.12)
        case .amber:
            fg = TerminalTheme.amber
            border = TerminalTheme.amber.opacity(configuration.isPressed ? 1.0 : 0.75)
            bg = TerminalTheme.amber.opacity(configuration.isPressed ? 0.22 : 0.10)
        case .destructive:
            fg = TerminalTheme.red
            border = TerminalTheme.red.opacity(configuration.isPressed ? 1.0 : 0.75)
            bg = TerminalTheme.red.opacity(configuration.isPressed ? 0.22 : 0.10)
        }

        return configuration.label
            .font(TerminalTheme.font(size: 11.5, weight: .medium))
            .foregroundColor(fg)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(bg)
            .cornerRadius(4)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(border, lineWidth: 1)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
    }
}

private struct TerminalInputModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(TerminalTheme.font(size: 12))
            .foregroundColor(TerminalTheme.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(TerminalTheme.inputSurface)
            .cornerRadius(4)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(TerminalTheme.border, lineWidth: 1)
            )
    }
}

extension View {
    func terminalInput() -> some View {
        modifier(TerminalInputModifier())
    }
}
