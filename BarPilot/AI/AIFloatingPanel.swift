//
//  AIFloatingPanel.swift
//  BarPilot
//
//  Terminal/CLI-styled floating NSPanel showing live streaming Markdown AI output.
//  Anchors below/above selected text (with automatic flip & near-cursor fallback),
//  supports thinking status, Stop (preserving partial output), Retry, Enter to copy
//  raw Markdown, Esc to close, and focus restoration to the previous application.
//

import AppKit

enum AIPanelPlacement: String, Codable, CaseIterable, Identifiable {
    case belowSelection
    case aboveSelection
    case nearCursor
    case bottomRight
    case topRight
    case center

    var id: String { rawValue }

    var localizedTitle: String {
        switch self {
        case .belowSelection: return L10n.tr("Below Selected Text")
        case .aboveSelection: return L10n.tr("Above Selected Text")
        case .nearCursor: return L10n.tr("Near Mouse Cursor")
        case .bottomRight: return L10n.tr("Bottom Right")
        case .topRight: return L10n.tr("Top Right")
        case .center: return L10n.tr("Screen Center")
        }
    }
}

enum AIPanelPreferences {
    static let placementDefaultsKey = "com.coldwave96.BarPilot.ai.panelPlacement"

    static var placement: AIPanelPlacement {
        get {
            guard let raw = UserDefaults.standard.string(forKey: placementDefaultsKey),
                  let parsed = AIPanelPlacement(rawValue: raw) else {
                return .belowSelection
            }
            return parsed
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: placementDefaultsKey)
        }
    }
}

enum AIPanelPositionCalculator {
    static func origin(
        placement: AIPanelPlacement,
        panelSize: NSSize,
        selectionRect: CGRect?,
        cursorPoint: NSPoint,
        visibleFrame: NSRect,
        margin: CGFloat = 14,
        gap: CGFloat = 10
    ) -> NSPoint {
        func clamp(_ point: NSPoint) -> NSPoint {
            let minX = visibleFrame.minX + margin
            let maxX = max(minX, visibleFrame.maxX - panelSize.width - margin)
            let minY = visibleFrame.minY + margin
            let maxY = max(minY, visibleFrame.maxY - panelSize.height - margin)
            return NSPoint(
                x: min(max(point.x, minX), maxX),
                y: min(max(point.y, minY), maxY)
            )
        }

        func nearCursorOrigin() -> NSPoint {
            let x = cursorPoint.x - panelSize.width * 0.5
            let belowY = cursorPoint.y - 16 - panelSize.height
            let aboveY = cursorPoint.y + 18
            if belowY >= visibleFrame.minY + margin {
                return clamp(NSPoint(x: x, y: belowY))
            }
            if aboveY + panelSize.height <= visibleFrame.maxY - margin {
                return clamp(NSPoint(x: x, y: aboveY))
            }
            return clamp(NSPoint(x: x, y: belowY))
        }

        func anchoredOrigin(preferAbove: Bool) -> NSPoint {
            guard let rect = selectionRect else { return nearCursorOrigin() }
            let x = rect.midX - panelSize.width * 0.5
            let belowY = rect.minY - gap - panelSize.height
            let aboveY = rect.maxY + gap
            let belowFits = belowY >= visibleFrame.minY + margin
            let aboveFits = aboveY + panelSize.height <= visibleFrame.maxY - margin
            if preferAbove {
                if aboveFits { return clamp(NSPoint(x: x, y: aboveY)) }
                if belowFits { return clamp(NSPoint(x: x, y: belowY)) }
            } else {
                if belowFits { return clamp(NSPoint(x: x, y: belowY)) }
                if aboveFits { return clamp(NSPoint(x: x, y: aboveY)) }
            }
            let spaceBelow = rect.minY - visibleFrame.minY
            let spaceAbove = visibleFrame.maxY - rect.maxY
            return clamp(NSPoint(x: x, y: spaceAbove >= spaceBelow ? aboveY : belowY))
        }

        let cornerInset = max(margin, 20)

        switch placement {
        case .belowSelection:
            return anchoredOrigin(preferAbove: false)

        case .aboveSelection:
            return anchoredOrigin(preferAbove: true)

        case .nearCursor:
            return nearCursorOrigin()

        case .bottomRight:
            return clamp(NSPoint(
                x: visibleFrame.maxX - panelSize.width - cornerInset,
                y: visibleFrame.minY + cornerInset
            ))

        case .topRight:
            return clamp(NSPoint(
                x: visibleFrame.maxX - panelSize.width - cornerInset,
                y: visibleFrame.maxY - panelSize.height - cornerInset
            ))

        case .center:
            return clamp(NSPoint(
                x: visibleFrame.midX - panelSize.width * 0.5,
                y: visibleFrame.midY - panelSize.height * 0.5
            ))
        }
    }
}

protocol AIFloatingPanelControlling: AnyObject {
    func showNotice(title: String, message: String, iconName: String?, autoDismissAfter: TimeInterval, anchorRect: CGRect?)
    func beginStreaming(
        title: String,
        iconName: String?,
        anchorRect: CGRect?,
        reposition: Bool,
        onStop: @escaping () -> Void,
        onRetry: @escaping () -> Void
    )
    func markThinking()
    func appendDelta(_ text: String)
    func finishStreaming()
    func failStreaming(message: String)
}

private final class FloatingKeyPanel: NSPanel {
    var onReturnKey: (() -> Void)?
    var onEscapeKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    private func handlePanelKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty else {
            return false
        }
        switch event.keyCode {
        case 36, 76: // Return / Keypad Enter
            onReturnKey?()
            return true
        case 53: // Escape
            onEscapeKey?()
            return true
        default:
            return false
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handlePanelKey(event) {
            return
        }
        super.sendEvent(event)
    }

    override func keyDown(with event: NSEvent) {
        if !handlePanelKey(event) {
            super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscapeKey?()
    }
}

final class AIFloatingPanel: AIFloatingPanelControlling {
    static let shared = AIFloatingPanel()

    let panel: NSPanel
    private let rootView = NSView()
    private let headerBar = NSView()
    private let headerDivider = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private let footerDivider = NSView()
    private let footerBar = NSView()
    private let hintLabel = NSTextField(labelWithString: "")
    private let actionStack = NSStackView()
    private let stopButton = NSButton(title: "", target: nil, action: nil)
    private let retryButton = NSButton(title: "", target: nil, action: nil)
    private let copyButton = NSButton(title: "", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)

    enum PanelMode: Equatable {
        case notice
        case thinking
        case streaming
        case stopped
        case done
        case error
    }

    var activatesOnPresent = true
    private(set) var mode: PanelMode = .notice
    var isStreaming: Bool { mode == .streaming || mode == .thinking }
    private var rawText = ""
    private var onStop: (() -> Void)?
    private var onRetry: (() -> Void)?
    private var autoDismissWorkItem: DispatchWorkItem?
    private var copiedResetWorkItem: DispatchWorkItem?
    private var pendingRenderWorkItem: DispatchWorkItem?
    private var lastRenderTime: CFTimeInterval = 0
    private let renderThrottleInterval: TimeInterval = 0.04
    private weak var previousFrontmostApp: NSRunningApplication?
    private var didActivateApp = false

    /// Raw Markdown text copied by Enter / Copy button.
    var currentText: String { rawText }
    var renderedAttributedText: NSAttributedString { textView.attributedString() }
    var isStopButtonVisible: Bool { !stopButton.isHidden }
    var isRetryButtonVisible: Bool { !retryButton.isHidden }

    private let streamSize = NSSize(width: 460, height: 280)
    private let noticeSize = NSSize(width: 380, height: 128)

    init() {
        let keyPanel = FloatingKeyPanel(
            contentRect: NSRect(origin: .zero, size: streamSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        keyPanel.appearance = NSAppearance(named: .darkAqua)
        keyPanel.level = .floating
        keyPanel.isOpaque = false
        keyPanel.backgroundColor = .clear
        keyPanel.hasShadow = true
        keyPanel.isMovableByWindowBackground = true
        keyPanel.hidesOnDeactivate = false
        keyPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel = keyPanel

        setupUI()

        keyPanel.onReturnKey = { [weak self] in
            guard let self, self.copyButton.isEnabled else { return }
            self.copyCurrentText()
        }
        keyPanel.onEscapeKey = { [weak self] in
            self?.close()
        }
    }

    private func makeDot(color: NSColor) -> NSView {
        let dot = NSView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.wantsLayer = true
        dot.layer?.backgroundColor = color.cgColor
        dot.layer?.cornerRadius = 4.5
        dot.setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 9),
            dot.heightAnchor.constraint(equalToConstant: 9),
        ])
        return dot
    }

    private func styleTerminalButton(_ button: NSButton, borderColor: NSColor, fillColor: NSColor) {
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 4
        button.layer?.borderWidth = 1
        button.layer?.borderColor = borderColor.cgColor
        button.layer?.backgroundColor = fillColor.cgColor
        button.setButtonType(.momentaryChange)
        button.focusRingType = .none
    }

    private func applyButtonTitle(_ button: NSButton, title: String, color: NSColor) {
        button.attributedTitle = NSAttributedString(
            string: "  \(title)  ",
            attributes: [
                .font: TerminalTheme.monoFont(size: 11, weight: .medium),
                .foregroundColor: color,
            ]
        )
    }

    private func setupUI() {
        rootView.wantsLayer = true
        rootView.layer?.backgroundColor = TerminalTheme.nsCanvas.withAlphaComponent(0.96).cgColor
        rootView.layer?.cornerRadius = 10
        rootView.layer?.masksToBounds = true
        rootView.layer?.borderWidth = 1
        rootView.layer?.borderColor = TerminalTheme.nsBorder.cgColor
        panel.contentView = rootView

        headerBar.translatesAutoresizingMaskIntoConstraints = false
        headerBar.wantsLayer = true
        headerBar.layer?.backgroundColor = TerminalTheme.nsSurface.cgColor

        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        headerDivider.wantsLayer = true
        headerDivider.layer?.backgroundColor = TerminalTheme.nsBorder.cgColor

        let dotsStack = NSStackView(views: [
            makeDot(color: TerminalTheme.nsDotRed),
            makeDot(color: TerminalTheme.nsDotYellow),
            makeDot(color: TerminalTheme.nsDotGreen),
        ])
        dotsStack.translatesAutoresizingMaskIntoConstraints = false
        dotsStack.orientation = .horizontal
        dotsStack.spacing = 5
        dotsStack.setAccessibilityElement(false)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = TerminalTheme.monoFont(size: 11.5, weight: .semibold)
        titleLabel.textColor = TerminalTheme.nsTextPrimary
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = TerminalTheme.monoFont(size: 10.5, weight: .semibold)
        statusLabel.textColor = TerminalTheme.nsGreen
        statusLabel.alignment = .right
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        headerBar.addSubview(dotsStack)
        headerBar.addSubview(titleLabel)
        headerBar.addSubview(statusLabel)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textColor = TerminalTheme.nsTextPrimary
        textView.font = TerminalTheme.monoFont(size: 12.5)
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView

        footerDivider.translatesAutoresizingMaskIntoConstraints = false
        footerDivider.wantsLayer = true
        footerDivider.layer?.backgroundColor = TerminalTheme.nsBorder.cgColor

        footerBar.translatesAutoresizingMaskIntoConstraints = false
        footerBar.wantsLayer = true
        footerBar.layer?.backgroundColor = TerminalTheme.nsSurface.cgColor

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = TerminalTheme.monoFont(size: 10.5)
        hintLabel.textColor = TerminalTheme.nsTextMuted
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        styleTerminalButton(stopButton, borderColor: TerminalTheme.nsAmber.withAlphaComponent(0.7), fillColor: TerminalTheme.nsAmber.withAlphaComponent(0.12))
        styleTerminalButton(retryButton, borderColor: TerminalTheme.nsCyan.withAlphaComponent(0.7), fillColor: TerminalTheme.nsCyan.withAlphaComponent(0.10))
        styleTerminalButton(copyButton, borderColor: TerminalTheme.nsGreen.withAlphaComponent(0.75), fillColor: TerminalTheme.nsGreen.withAlphaComponent(0.12))
        styleTerminalButton(closeButton, borderColor: TerminalTheme.nsBorder, fillColor: TerminalTheme.nsInputSurface)

        for button in [stopButton, retryButton, copyButton, closeButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.target = self
            button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        }
        stopButton.action = #selector(handleStopClicked)
        retryButton.action = #selector(handleRetryClicked)
        copyButton.action = #selector(handleCopyClicked)
        closeButton.action = #selector(handleCloseClicked)

        actionStack.translatesAutoresizingMaskIntoConstraints = false
        actionStack.orientation = .horizontal
        actionStack.alignment = .centerY
        actionStack.spacing = 6
        actionStack.detachesHiddenViews = true
        actionStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionStack.addArrangedSubview(stopButton)
        actionStack.addArrangedSubview(retryButton)
        actionStack.addArrangedSubview(copyButton)
        actionStack.addArrangedSubview(closeButton)

        footerBar.addSubview(hintLabel)
        footerBar.addSubview(actionStack)

        rootView.addSubview(headerBar)
        rootView.addSubview(headerDivider)
        rootView.addSubview(scrollView)
        rootView.addSubview(footerDivider)
        rootView.addSubview(footerBar)

        NSLayoutConstraint.activate([
            headerBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            headerBar.topAnchor.constraint(equalTo: rootView.topAnchor),
            headerBar.heightAnchor.constraint(equalToConstant: 32),

            dotsStack.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 12),
            dotsStack.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            titleLabel.leadingAnchor.constraint(equalTo: dotsStack.trailingAnchor, constant: 10),
            titleLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusLabel.leadingAnchor, constant: -8),

            statusLabel.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -12),
            statusLabel.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),

            headerDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            headerDivider.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1),

            scrollView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor, constant: 10),
            scrollView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor, constant: -10),
            scrollView.topAnchor.constraint(equalTo: headerDivider.bottomAnchor, constant: 6),
            scrollView.bottomAnchor.constraint(equalTo: footerDivider.topAnchor, constant: -6),

            footerDivider.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerDivider.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerDivider.bottomAnchor.constraint(equalTo: footerBar.topAnchor),
            footerDivider.heightAnchor.constraint(equalToConstant: 1),

            footerBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            footerBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            footerBar.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
            footerBar.heightAnchor.constraint(equalToConstant: 34),

            hintLabel.leadingAnchor.constraint(equalTo: footerBar.leadingAnchor, constant: 12),
            hintLabel.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
            hintLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionStack.leadingAnchor, constant: -8),

            actionStack.trailingAnchor.constraint(equalTo: footerBar.trailingAnchor, constant: -10),
            actionStack.centerYAnchor.constraint(equalTo: footerBar.centerYAnchor),
        ])

        refreshLocalizedButtons()
        updateFooterButtons()
    }

    private func refreshLocalizedButtons() {
        hintLabel.stringValue = NSLocalizedString("↵ Copy · ⎋ Close", bundle: L10n.bundle, comment: "AI floating panel hint")
        applyButtonTitle(stopButton, title: NSLocalizedString("Stop", bundle: L10n.bundle, comment: "AI floating panel button"), color: TerminalTheme.nsAmber)
        applyButtonTitle(retryButton, title: NSLocalizedString("Retry", bundle: L10n.bundle, comment: "AI floating panel button"), color: TerminalTheme.nsCyan)
        applyButtonTitle(copyButton, title: NSLocalizedString("Copy", bundle: L10n.bundle, comment: "AI floating panel button"), color: TerminalTheme.nsGreen)
        applyButtonTitle(closeButton, title: NSLocalizedString("Close", bundle: L10n.bundle, comment: "AI floating panel button"), color: TerminalTheme.nsTextSecondary)
    }

    private func setCommandTitle(_ actionTitle: String) {
        let result = NSMutableAttributedString(
            string: "$ ",
            attributes: [
                .font: TerminalTheme.monoFont(size: 11.5, weight: .bold),
                .foregroundColor: TerminalTheme.nsGreen,
            ]
        )
        result.append(NSAttributedString(
            string: "ai --run \(actionTitle)",
            attributes: [
                .font: TerminalTheme.monoFont(size: 11.5, weight: .medium),
                .foregroundColor: TerminalTheme.nsTextPrimary,
            ]
        ))
        titleLabel.attributedStringValue = result
    }

    private func updateFooterButtons() {
        switch mode {
        case .notice:
            stopButton.isHidden = true
            retryButton.isHidden = true
            copyButton.isEnabled = false
            copyButton.alphaValue = 0.4
        case .thinking, .streaming:
            stopButton.isHidden = false
            retryButton.isHidden = true
            copyButton.isEnabled = !rawText.isEmpty
            copyButton.alphaValue = copyButton.isEnabled ? 1.0 : 0.4
        case .stopped, .done, .error:
            stopButton.isHidden = true
            retryButton.isHidden = (onRetry == nil)
            copyButton.isEnabled = !rawText.isEmpty
            copyButton.alphaValue = copyButton.isEnabled ? 1.0 : 0.4
        }
    }

    private func targetScreen(anchorRect: CGRect?, cursorPoint: NSPoint) -> NSScreen? {
        if let anchorRect {
            let center = NSPoint(x: anchorRect.midX, y: anchorRect.midY)
            if let match = NSScreen.screens.first(where: { $0.frame.contains(center) }) {
                return match
            }
        }
        if let cursorScreen = NSScreen.screens.first(where: { $0.frame.contains(cursorPoint) }) {
            return cursorScreen
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func positionPanel(size: NSSize, anchorRect: CGRect?) {
        let cursor = NSEvent.mouseLocation
        let visible = targetScreen(anchorRect: anchorRect, cursorPoint: cursor)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = AIPanelPositionCalculator.origin(
            placement: AIPanelPreferences.placement,
            panelSize: size,
            selectionRect: anchorRect,
            cursorPoint: cursor,
            visibleFrame: visible
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func cancelTimers() {
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil
        copiedResetWorkItem?.cancel()
        copiedResetWorkItem = nil
        pendingRenderWorkItem?.cancel()
        pendingRenderWorkItem = nil
    }

    private func applyStatusForCurrentMode() {
        switch mode {
        case .notice:
            statusLabel.stringValue = "[INFO]"
            statusLabel.textColor = TerminalTheme.nsAmber
            rootView.layer?.borderColor = TerminalTheme.nsBorder.cgColor
        case .thinking:
            statusLabel.stringValue = "[\(NSLocalizedString("Thinking…", bundle: L10n.bundle, comment: "AI floating panel status"))]"
            statusLabel.textColor = TerminalTheme.nsAmber
            rootView.layer?.borderColor = TerminalTheme.nsAmber.withAlphaComponent(0.75).cgColor
        case .streaming:
            statusLabel.stringValue = "[\(NSLocalizedString("Streaming…", bundle: L10n.bundle, comment: "AI floating panel status"))]"
            statusLabel.textColor = TerminalTheme.nsGreen
            rootView.layer?.borderColor = TerminalTheme.nsGreen.withAlphaComponent(0.8).cgColor
        case .stopped:
            statusLabel.stringValue = "[\(NSLocalizedString("Stopped", bundle: L10n.bundle, comment: "AI floating panel status"))]"
            statusLabel.textColor = TerminalTheme.nsAmber
            rootView.layer?.borderColor = TerminalTheme.nsBorder.cgColor
        case .done:
            statusLabel.stringValue = "[\(NSLocalizedString("Done", bundle: L10n.bundle, comment: "AI floating panel status"))]"
            statusLabel.textColor = TerminalTheme.nsGreen
            rootView.layer?.borderColor = TerminalTheme.nsBorder.cgColor
        case .error:
            statusLabel.stringValue = "[\(NSLocalizedString("Error", bundle: L10n.bundle, comment: "AI floating panel status"))]"
            statusLabel.textColor = TerminalTheme.nsRed
            rootView.layer?.borderColor = TerminalTheme.nsRed.withAlphaComponent(0.8).cgColor
        }
        updateFooterButtons()
    }

    private func applyRenderedMarkdown(scrollToTop: Bool) {
        let clipBounds = scrollView.contentView.bounds
        let docHeight = textView.bounds.height
        let isNearBottom = docHeight <= clipBounds.height + 24 || clipBounds.maxY >= docHeight - 24
        let savedScrollOrigin = clipBounds.origin
        let previousSelection = textView.selectedRanges

        let rendered = MarkdownAttributedRenderer.render(rawText)
        if let storage = textView.textStorage {
            storage.setAttributedString(rendered)
        } else {
            textView.string = rawText
        }

        let maxLen = rendered.length
        let clampedRanges = previousSelection.compactMap { value -> NSValue? in
            let range = value.rangeValue
            guard range.length > 0, range.location < maxLen else { return nil }
            let length = min(range.length, maxLen - range.location)
            return length > 0 ? NSValue(range: NSRange(location: range.location, length: length)) : nil
        }
        if !clampedRanges.isEmpty {
            textView.selectedRanges = clampedRanges
        }

        if scrollToTop {
            textView.scroll(.zero)
        } else if isNearBottom {
            textView.scrollToEndOfDocument(nil)
        } else {
            textView.scroll(savedScrollOrigin)
        }
    }

    private func renderMarkdown(immediate: Bool) {
        let now = CACurrentMediaTime()
        if immediate {
            pendingRenderWorkItem?.cancel()
            pendingRenderWorkItem = nil
            applyRenderedMarkdown(scrollToTop: mode == .notice)
            lastRenderTime = now
            return
        }

        let elapsed = now - lastRenderTime
        if elapsed >= renderThrottleInterval && pendingRenderWorkItem == nil {
            applyRenderedMarkdown(scrollToTop: false)
            lastRenderTime = now
            return
        }

        guard pendingRenderWorkItem == nil else { return }
        let delay = max(0.005, renderThrottleInterval - elapsed)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingRenderWorkItem = nil
            self.applyRenderedMarkdown(scrollToTop: false)
            self.lastRenderTime = CACurrentMediaTime()
        }
        pendingRenderWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func presentPanel(size: NSSize, anchorRect: CGRect?, reposition: Bool = true) {
        if reposition || !panel.isVisible {
            positionPanel(size: size, anchorRect: anchorRect)
        }
        guard activatesOnPresent else { return }
        if let frontmost = NSWorkspace.shared.frontmostApplication,
           frontmost.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousFrontmostApp = frontmost
        }
        didActivateApp = true
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showNotice(title: String, message: String, iconName _: String?, autoDismissAfter: TimeInterval = 3.0, anchorRect: CGRect? = nil) {
        cancelTimers()
        let prevStop = isStreaming ? onStop : nil
        mode = .notice
        onStop = nil
        onRetry = nil
        prevStop?()
        refreshLocalizedButtons()
        setCommandTitle(title)
        rawText = message
        applyStatusForCurrentMode()
        renderMarkdown(immediate: true)
        presentPanel(size: noticeSize, anchorRect: anchorRect)

        if autoDismissAfter > 0 {
            let work = DispatchWorkItem { [weak self] in
                self?.close()
            }
            autoDismissWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + autoDismissAfter, execute: work)
        }
    }

    func beginStreaming(
        title: String,
        iconName _: String?,
        anchorRect: CGRect? = nil,
        reposition: Bool = true,
        onStop: @escaping () -> Void,
        onRetry: @escaping () -> Void
    ) {
        cancelTimers()
        lastRenderTime = 0
        mode = .streaming
        self.onStop = onStop
        self.onRetry = onRetry
        refreshLocalizedButtons()
        setCommandTitle(title)
        rawText = ""
        textView.string = ""
        applyStatusForCurrentMode()
        presentPanel(size: streamSize, anchorRect: anchorRect, reposition: reposition)
    }

    func markThinking() {
        guard mode == .streaming && rawText.isEmpty else { return }
        mode = .thinking
        applyStatusForCurrentMode()
    }

    func appendDelta(_ text: String) {
        guard isStreaming, !text.isEmpty else { return }
        if mode == .thinking {
            mode = .streaming
            applyStatusForCurrentMode()
        }
        rawText.append(text)
        copyButton.isEnabled = !rawText.isEmpty
        copyButton.alphaValue = copyButton.isEnabled ? 1.0 : 0.4
        renderMarkdown(immediate: false)
    }

    func finishStreaming() {
        guard isStreaming else { return }
        mode = .done
        onStop = nil
        renderMarkdown(immediate: true)
        applyStatusForCurrentMode()
    }

    func stopStreaming() {
        guard isStreaming else { return }
        mode = .stopped
        onStop = nil
        renderMarkdown(immediate: true)
        applyStatusForCurrentMode()
    }

    func failStreaming(message: String) {
        guard isStreaming else { return }
        mode = .error
        onStop = nil
        if rawText.isEmpty {
            rawText = message
        } else {
            rawText.append("\n\n" + message)
        }
        renderMarkdown(immediate: true)
        applyStatusForCurrentMode()
    }

    @objc func handleStopClicked() {
        guard isStreaming else { return }
        let stopCallback = onStop
        stopStreaming()
        stopCallback?()
    }

    @objc func handleRetryClicked() {
        guard !isStreaming, let retryCallback = onRetry else { return }
        retryCallback()
    }

    @objc private func handleCopyClicked() {
        copyCurrentText()
    }

    @objc private func handleCloseClicked() {
        close()
    }

    func copyCurrentText(to pasteboard: NSPasteboard = .general) {
        let text = rawText
        guard !text.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        copiedResetWorkItem?.cancel()
        statusLabel.stringValue = "[\(NSLocalizedString("Copied", bundle: L10n.bundle, comment: "AI floating panel status"))]"
        statusLabel.textColor = TerminalTheme.nsCyan
        let work = DispatchWorkItem { [weak self] in
            self?.applyStatusForCurrentMode()
        }
        copiedResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func close() {
        cancelTimers()
        let stopCallback = isStreaming ? onStop : nil
        mode = .notice
        onStop = nil
        onRetry = nil
        rawText = ""
        textView.string = ""
        stopCallback?()
        panel.orderOut(nil)

        if didActivateApp {
            didActivateApp = false
            let restoreTarget = previousFrontmostApp
            previousFrontmostApp = nil
            if NSApp.isActive {
                restoreTarget?.activate(options: [])
            }
        }
    }
}
