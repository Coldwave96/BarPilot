//
//  PreferencesWindowController.swift
//  BarPilot
//
//  Hosts the Terminal/CLI-styled two-column SwiftUI PreferencesView inside a dark NSWindow.
//

import Combine
import SwiftUI

final class PreferencesWindowController: NSWindowController, NSWindowDelegate {
    static let shared = PreferencesWindowController()

    private let viewModel = PreferencesViewModel()
    private var cancellables = Set<AnyCancellable>()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)

        window.delegate = self
        applyWindowStyle(to: window)
        window.contentViewController = makeContentController()
        window.contentMinSize = NSSize(width: 720, height: 520)
        window.setContentSize(NSSize(width: 820, height: 620))
        window.center()
        window.setFrameAutosaveName("PreferencesWindow")
        window.isReleasedWhenClosed = false

        NotificationCenter.default.publisher(for: L10n.languageDidChange)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.languageDidChange() }
            .store(in: &cancellables)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func applyWindowStyle(to window: NSWindow) {
        window.title = NSLocalizedString("Preferences", bundle: L10n.bundle, comment: "Preferences window title")
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = TerminalTheme.nsCanvas
        window.titlebarAppearsTransparent = true
    }

    private func makeContentController() -> NSViewController {
        NSHostingController(rootView: PreferencesView(viewModel: viewModel).appLocalized())
    }

    func show() {
        if window?.isVisible != true {
            viewModel.reloadFromStorage()
        }
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_: Notification) {
        viewModel.cancelPendingRequests()
    }

    private func languageDidChange() {
        guard let window else { return }
        let frame = window.frame
        viewModel.clearFeedback()
        applyWindowStyle(to: window)
        window.contentViewController = makeContentController()
        window.setFrame(frame, display: true)
    }
}
