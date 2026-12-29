//
//  MarkdownAttributedRenderer.swift
//  BarPilot
//
//  Zero-dependency Terminal/CLI-styled Markdown -> NSAttributedString renderer
//  for streaming AI output inside AIFloatingPanel.
//

import AppKit
import Foundation

enum MarkdownAttributedRenderer {
    private static let bodyFont = TerminalTheme.monoFont(size: 12.5, weight: .regular)
    private static let boldFont = TerminalTheme.monoFont(size: 12.5, weight: .bold)
    private static let italicFont = NSFontManager.shared.convert(bodyFont, toHaveTrait: .italicFontMask)
    private static let inlineCodeFont = TerminalTheme.monoFont(size: 12, weight: .medium)
    private static let codeBlockFont = TerminalTheme.monoFont(size: 11.5, weight: .regular)

    private static let heading1Font = TerminalTheme.monoFont(size: 14.5, weight: .bold)
    private static let heading2Font = TerminalTheme.monoFont(size: 13.5, weight: .bold)
    private static let heading3Font = TerminalTheme.monoFont(size: 12.8, weight: .bold)
    private static let headingSubFont = TerminalTheme.monoFont(size: 12.5, weight: .bold)

    private static let inlineCodeBackground = TerminalTheme.nsSurface
    private static let codeBlockBackground = TerminalTheme.nsInputSurface

    private static let bodyParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2.5
        style.paragraphSpacing = 3
        return style
    }()

    private static let headingParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 5
        style.paragraphSpacing = 3
        return style
    }()

    private static let unorderedListStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2.5
        style.paragraphSpacing = 2.5
        style.firstLineHeadIndent = 4
        style.headIndent = 18
        return style
    }()

    private static let orderedListStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2.5
        style.paragraphSpacing = 2.5
        style.firstLineHeadIndent = 4
        style.headIndent = 22
        return style
    }()

    private static let codeBlockParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2.5
        style.paragraphSpacing = 6
        style.firstLineHeadIndent = 8
        style.headIndent = 8
        style.tailIndent = -8
        return style
    }()

    private static let bodyAttributes: [NSAttributedString.Key: Any] = [
        .font: bodyFont,
        .foregroundColor: TerminalTheme.nsTextPrimary,
        .paragraphStyle: bodyParagraphStyle,
    ]

    private static let codeBlockAttributes: [NSAttributedString.Key: Any] = [
        .font: codeBlockFont,
        .foregroundColor: TerminalTheme.nsTextPrimary,
        .backgroundColor: codeBlockBackground,
        .paragraphStyle: codeBlockParagraphStyle,
    ]

    private static let unorderedBulletAttributes: [NSAttributedString.Key: Any] = [
        .font: boldFont,
        .foregroundColor: TerminalTheme.nsAmber,
        .paragraphStyle: unorderedListStyle,
    ]

    private static let orderedBulletAttributes: [NSAttributedString.Key: Any] = [
        .font: boldFont,
        .foregroundColor: TerminalTheme.nsAmber,
        .paragraphStyle: orderedListStyle,
    ]

    static func render(_ markdown: String) -> NSAttributedString {
        guard !markdown.isEmpty else {
            return NSAttributedString()
        }

        let normalized = markdown.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        let result = NSMutableAttributedString()
        result.beginEditing()
        defer { result.endEditing() }

        var inCodeBlock = false
        var codeBlockLines: [String] = []

        func flushCodeBlock(appendNewline: Bool) {
            guard !codeBlockLines.isEmpty else { return }
            let blockText = codeBlockLines.joined(separator: "\n")
            codeBlockLines.removeAll(keepingCapacity: true)
            result.append(NSAttributedString(string: blockText, attributes: codeBlockAttributes))
            if appendNewline {
                result.append(NSAttributedString(string: "\n", attributes: codeBlockAttributes))
            }
        }

        for (index, line) in lines.enumerated() {
            let isLastLine = index == lines.count - 1
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                if inCodeBlock {
                    let afterFence = trimmed.dropFirst(3)
                    if afterFence.allSatisfy({ $0 == "`" || $0.isWhitespace }) {
                        inCodeBlock = false
                        flushCodeBlock(appendNewline: !isLastLine)
                        continue
                    }
                } else {
                    inCodeBlock = true
                    codeBlockLines.removeAll(keepingCapacity: true)
                    continue
                }
            }

            if inCodeBlock {
                codeBlockLines.append(line)
                continue
            }

            let (renderedLine, newlineAttrs) = renderSingleLine(line)
            result.append(renderedLine)
            if !isLastLine {
                result.append(NSAttributedString(string: "\n", attributes: newlineAttrs))
            }
        }

        if inCodeBlock && !codeBlockLines.isEmpty {
            flushCodeBlock(appendNewline: false)
        }

        return result
    }

    private static func renderSingleLine(_ line: String) -> (NSAttributedString, [NSAttributedString.Key: Any]) {
        if let heading = parseHeading(line) {
            let font: NSFont
            switch heading.level {
            case 1: font = heading1Font
            case 2: font = heading2Font
            case 3: font = heading3Font
            default: font = headingSubFont
            }
            let newlineAttrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: TerminalTheme.nsGreen,
                .paragraphStyle: headingParagraphStyle,
            ]
            return (
                renderInline(heading.text, baseFont: font, baseColor: TerminalTheme.nsGreen, paragraphStyle: headingParagraphStyle),
                newlineAttrs
            )
        }

        if let list = parseUnorderedList(line) {
            let output = NSMutableAttributedString(string: "• ", attributes: unorderedBulletAttributes)
            output.append(renderInline(list, baseFont: bodyFont, baseColor: TerminalTheme.nsTextPrimary, paragraphStyle: unorderedListStyle))
            let newlineAttrs: [NSAttributedString.Key: Any] = [
                .font: bodyFont,
                .foregroundColor: TerminalTheme.nsTextPrimary,
                .paragraphStyle: unorderedListStyle,
            ]
            return (output, newlineAttrs)
        }

        if let ordered = parseOrderedList(line) {
            let output = NSMutableAttributedString(string: "\(ordered.marker) ", attributes: orderedBulletAttributes)
            output.append(renderInline(ordered.text, baseFont: bodyFont, baseColor: TerminalTheme.nsTextPrimary, paragraphStyle: orderedListStyle))
            let newlineAttrs: [NSAttributedString.Key: Any] = [
                .font: bodyFont,
                .foregroundColor: TerminalTheme.nsTextPrimary,
                .paragraphStyle: orderedListStyle,
            ]
            return (output, newlineAttrs)
        }

        return (
            renderInline(line, baseFont: bodyFont, baseColor: TerminalTheme.nsTextPrimary, paragraphStyle: bodyParagraphStyle),
            bodyAttributes
        )
    }

    private static func parseHeading(_ line: String) -> (level: Int, text: String)? {
        let leadingTrimmed = line.drop(while: { $0 == " " })
        let hashes = leadingTrimmed.prefix(while: { $0 == "#" })
        guard (1 ... 6).contains(hashes.count) else { return nil }
        let remainder = leadingTrimmed.dropFirst(hashes.count)
        guard remainder.first == " " else { return nil }
        return (hashes.count, String(remainder.dropFirst()))
    }

    private static func parseUnorderedList(_ line: String) -> String? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard let first = trimmed.first, first == "-" || first == "*" || first == "•" else { return nil }
        let rest = trimmed.dropFirst()
        guard rest.first == " " else { return nil }
        return String(rest.dropFirst())
    }

    private static func parseOrderedList(_ line: String) -> (marker: String, text: String)? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        let digits = trimmed.prefix(while: { $0.isNumber })
        guard !digits.isEmpty else { return nil }
        let afterDigits = trimmed.dropFirst(digits.count)
        guard afterDigits.first == "." else { return nil }
        let afterDot = afterDigits.dropFirst()
        guard afterDot.first == " " else { return nil }
        return ("\(digits).", String(afterDot.dropFirst()))
    }

    private static func renderInline(
        _ text: String,
        baseFont: NSFont,
        baseColor: NSColor,
        paragraphStyle: NSParagraphStyle
    ) -> NSAttributedString {
        let baseAttrs: [NSAttributedString.Key: Any] = [
            .font: baseFont,
            .foregroundColor: baseColor,
            .paragraphStyle: paragraphStyle,
        ]
        guard text.contains("`") || text.contains("*") else {
            return NSAttributedString(string: text, attributes: baseAttrs)
        }

        let result = NSMutableAttributedString()
        let chars = Array(text)
        let count = chars.count
        var i = 0
        var buffer = ""

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            result.append(NSAttributedString(string: buffer, attributes: baseAttrs))
            buffer.removeAll(keepingCapacity: true)
        }

        while i < count {
            // Inline code: `code` (non-empty)
            if chars[i] == "`" {
                if let closing = findSingleChar("`", in: chars, startingAt: i + 1),
                   closing > i + 1 {
                    flushBuffer()
                    let codeText = String(chars[(i + 1) ..< closing])
                    let codeAttrs: [NSAttributedString.Key: Any] = [
                        .font: inlineCodeFont,
                        .foregroundColor: TerminalTheme.nsCyan,
                        .backgroundColor: inlineCodeBackground,
                        .paragraphStyle: paragraphStyle,
                    ]
                    result.append(NSAttributedString(string: codeText, attributes: codeAttrs))
                    i = closing + 1
                    continue
                }
            }

            // Bold: **text** (non-empty)
            if i + 1 < count, chars[i] == "*", chars[i + 1] == "*" {
                if let closing = findDoubleAsterisk(in: chars, startingAt: i + 2),
                   closing > i + 2 {
                    flushBuffer()
                    let boldText = String(chars[(i + 2) ..< closing])
                    let effectiveBold = baseFont == bodyFont
                        ? boldFont
                        : NSFontManager.shared.convert(baseFont, toHaveTrait: .boldFontMask)
                    var attrs = baseAttrs
                    attrs[.font] = effectiveBold
                    result.append(NSAttributedString(string: boldText, attributes: attrs))
                    i = closing + 2
                    continue
                }
            }

            // Italic: *text* (non-empty, not starting/ending with space, skipping ** runs)
            if chars[i] == "*", i + 1 < count, chars[i + 1] != " ", chars[i + 1] != "*" {
                if let closing = findSingleAsterisk(in: chars, startingAt: i + 1),
                   closing > i + 1,
                   chars[closing - 1] != " " {
                    flushBuffer()
                    let italicText = String(chars[(i + 1) ..< closing])
                    let effectiveItalic = baseFont == bodyFont
                        ? italicFont
                        : NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
                    var attrs = baseAttrs
                    attrs[.font] = effectiveItalic
                    result.append(NSAttributedString(string: italicText, attributes: attrs))
                    i = closing + 1
                    continue
                }
            }

            buffer.append(chars[i])
            i += 1
        }

        flushBuffer()
        return result
    }

    private static func findSingleChar(_ target: Character, in chars: [Character], startingAt start: Int) -> Int? {
        var idx = start
        while idx < chars.count {
            if chars[idx] == target {
                return idx
            }
            idx += 1
        }
        return nil
    }

    private static func findSingleAsterisk(in chars: [Character], startingAt start: Int) -> Int? {
        var idx = start
        while idx < chars.count {
            if chars[idx] == "*" {
                if idx + 1 < chars.count && chars[idx + 1] == "*" {
                    idx += 2
                    continue
                }
                return idx
            }
            idx += 1
        }
        return nil
    }

    private static func findDoubleAsterisk(in chars: [Character], startingAt start: Int) -> Int? {
        var idx = start
        while idx + 1 < chars.count {
            if chars[idx] == "*", chars[idx + 1] == "*" {
                return idx
            }
            idx += 1
        }
        return nil
    }
}
