//
//  AIFloatingPanel.swift
//  BarPilot
//
//  Borderless, translucent floating NSPanel showing live streaming AI output.
//  Supports Enter to copy and Esc to close. Never simulates Cmd+V paste.
//

import AppKit

protocol AIFloatingPanelControlling: AnyObject {
    func showNotice(title: String, message: String, iconName: String?, autoDismissAfter: TimeInterval)
    func beginStreaming(title: String, iconName: String?, onCancel: @escaping () -> Void)
    func appendDelta(_ text: String)
    func finishStreaming()
    func failStreaming(message: String)
}

private final class FloatingKeyPanel: NSPanel {
    var onReturnKey: (() -> Void)?
    var onEscapeKey: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: // Return / Keypad Enter
            onReturnKey?()
        case 53: // Escape
            onEscapeKey?()
        default:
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
    private let effectView = NSVisualEffectView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let scrollView = NSScrollView()
    private let textView = NSTextView()
    private let hintLabel = NSTextField(labelWithString: "")
    private let copyButton = NSButton(title: "", target: nil, action: nil)
    private let closeButton = NSButton(title: "", target: nil, action: nil)

    private enum PanelMode {
        case notice, streaming, done, error
    }

    private static let bodyTextAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13),
        .foregroundColor: NSColor.labelColor,
    ]

    var activatesOnPresent = true
    private var mode: PanelMode = .notice
    var isStreaming: Bool { mode == .streaming }
    private var onCancel: (() -> Void)?
    private var autoDismissWorkItem: DispatchWorkItem?
    private var copiedResetWorkItem: DispatchWorkItem?

    var currentText: String { textView.string }

    private let streamSize = NSSize(width: 400, height: 240)
    private let noticeSize = NSSize(width: 360, height: 120)
    private let edgeInset: CGFloat = 20

    init() {
        let keyPanel = FloatingKeyPanel(
            contentRect: NSRect(origin: .zero, size: streamSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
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

    private func setupUI() {
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.wantsLayer = true
        effectView.layer?.cornerRadius = 14
        effectView.layer?.masksToBounds = true
        effectView.layer?.borderWidth = 1
        effectView.layer?.borderColor = NSColor(white: 1, alpha: 0.16).cgColor
        panel.contentView = effectView

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.contentTintColor = .labelColor

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = .labelColor
        titleLabel.lineBreakMode = .byTruncatingTail

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.alignment = .right

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.textColor = .labelColor
        textView.font = NSFont.systemFont(ofSize: 13)
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        scrollView.documentView = textView

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = NSFont.systemFont(ofSize: 10.5)
        hintLabel.textColor = .tertiaryLabelColor

        copyButton.translatesAutoresizingMaskIntoConstraints = false
        copyButton.bezelStyle = .rounded
        copyButton.controlSize = .small
        copyButton.target = self
        copyButton.action = #selector(handleCopyClicked)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.bezelStyle = .rounded
        closeButton.controlSize = .small
        closeButton.target = self
        closeButton.action = #selector(handleCloseClicked)

        effectView.addSubview(iconView)
        effectView.addSubview(titleLabel)
        effectView.addSubview(statusLabel)
        effectView.addSubview(scrollView)
        effectView.addSubview(hintLabel)
        effectView.addSubview(copyButton)
        effectView.addSubview(closeButton)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),
            iconView.topAnchor.constraint(equalTo: effectView.topAnchor, constant: 12),
            iconView.widthAnchor.constraint(equalToConstant: 16),
            iconView.heightAnchor.constraint(equalToConstant: 16),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusLabel.leadingAnchor, constant: -8),

            statusLabel.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -14),
            statusLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),

            scrollView.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 12),
            scrollView.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -12),
            scrollView.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 8),
            scrollView.bottomAnchor.constraint(equalTo: closeButton.topAnchor, constant: -10),

            hintLabel.leadingAnchor.constraint(equalTo: effectView.leadingAnchor, constant: 14),
            hintLabel.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),

            closeButton.trailingAnchor.constraint(equalTo: effectView.trailingAnchor, constant: -12),
            closeButton.bottomAnchor.constraint(equalTo: effectView.bottomAnchor, constant: -10),

            copyButton.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -8),
            copyButton.centerYAnchor.constraint(equalTo: closeButton.centerYAnchor),
        ])

        refreshLocalizedButtons()
    }

    private func refreshLocalizedButtons() {
        hintLabel.stringValue = NSLocalizedString("↵ Copy · ⎋ Close", bundle: L10n.bundle, comment: "AI floating panel hint")
        copyButton.title = NSLocalizedString("Copy", bundle: L10n.bundle, comment: "AI floating panel button")
        closeButton.title = NSLocalizedString("Close", bundle: L10n.bundle, comment: "AI floating panel button")
    }

    private func positionBottomRight(size: NSSize) {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let origin = NSPoint(
            x: visible.maxX - size.width - edgeInset,
            y: visible.minY + edgeInset
        )
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    private func setIcon(named iconName: String?) {
        let symbolName = iconName.flatMap { $0.isEmpty ? nil : $0 } ?? "sparkles"
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
            ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)
        image?.isTemplate = true
        iconView.image = image
    }

    private func cancelTimers() {
        autoDismissWorkItem?.cancel()
        autoDismissWorkItem = nil
        copiedResetWorkItem?.cancel()
        copiedResetWorkItem = nil
    }

    private func applyStatusForCurrentMode() {
        switch mode {
        case .notice:
            statusLabel.stringValue = ""
            statusLabel.textColor = .secondaryLabelColor
        case .streaming:
            statusLabel.stringValue = NSLocalizedString("Streaming…", bundle: L10n.bundle, comment: "AI floating panel status")
            statusLabel.textColor = .secondaryLabelColor
        case .done:
            statusLabel.stringValue = NSLocalizedString("Done", bundle: L10n.bundle, comment: "AI floating panel status")
            statusLabel.textColor = .systemGreen
        case .error:
            statusLabel.stringValue = NSLocalizedString("Error", bundle: L10n.bundle, comment: "AI floating panel status")
            statusLabel.textColor = .systemRed
        }
    }

    private func presentPanel(size: NSSize) {
        positionBottomRight(size: size)
        guard activatesOnPresent else { return }
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func showNotice(title: String, message: String, iconName: String?, autoDismissAfter: TimeInterval = 3.0) {
        cancelTimers()
        let prevCancel = isStreaming ? onCancel : nil
        mode = .notice
        onCancel = nil
        prevCancel?()
        refreshLocalizedButtons()
        setIcon(named: iconName ?? "exclamationmark.triangle")
        titleLabel.stringValue = title
        applyStatusForCurrentMode()
        textView.string = message
        copyButton.isEnabled = false
        presentPanel(size: noticeSize)

        if autoDismissAfter > 0 {
            let work = DispatchWorkItem { [weak self] in
                self?.close()
            }
            autoDismissWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + autoDismissAfter, execute: work)
        }
    }

    func beginStreaming(title: String, iconName: String?, onCancel: @escaping () -> Void) {
        cancelTimers()
        mode = .streaming
        self.onCancel = onCancel
        refreshLocalizedButtons()
        setIcon(named: iconName)
        titleLabel.stringValue = title
        applyStatusForCurrentMode()
        textView.string = ""
        copyButton.isEnabled = false
        presentPanel(size: streamSize)
    }

    func appendDelta(_ text: String) {
        guard !text.isEmpty else { return }
        if let storage = textView.textStorage {
            storage.append(NSAttributedString(string: text, attributes: Self.bodyTextAttributes))
        } else {
            textView.string.append(text)
        }
        copyButton.isEnabled = !textView.string.isEmpty
        textView.scrollToEndOfDocument(nil)
    }

    func finishStreaming() {
        mode = .done
        onCancel = nil
        applyStatusForCurrentMode()
        copyButton.isEnabled = !textView.string.isEmpty
    }

    func failStreaming(message: String) {
        mode = .error
        onCancel = nil
        applyStatusForCurrentMode()
        if textView.string.isEmpty {
            textView.string = message
        } else {
            appendDelta("\n\n" + message)
        }
        copyButton.isEnabled = !textView.string.isEmpty
    }

    @objc private func handleCopyClicked() {
        copyCurrentText()
    }

    @objc private func handleCloseClicked() {
        close()
    }

    func copyCurrentText(to pasteboard: NSPasteboard = .general) {
        let text = textView.string
        guard !text.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        copiedResetWorkItem?.cancel()
        statusLabel.stringValue = NSLocalizedString("Copied", bundle: L10n.bundle, comment: "AI floating panel status")
        statusLabel.textColor = .controlAccentColor
        let work = DispatchWorkItem { [weak self] in
            self?.applyStatusForCurrentMode()
        }
        copiedResetWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    func close() {
        cancelTimers()
        let cancelCallback = isStreaming ? onCancel : nil
        mode = .notice
        onCancel = nil
        cancelCallback?()
        panel.orderOut(nil)
    }
}
