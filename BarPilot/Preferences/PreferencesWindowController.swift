//
//  PreferencesWindowController.swift
//  BarPilot
//
//  Hosts the SwiftUI PreferencesView inside a standard macOS NSWindow.
//

import Combine
import SwiftUI

final class PreferencesWindowController: NSWindowController {
    static let shared = PreferencesWindowController()

    private let viewModel = PreferencesViewModel()
    private var cancellables = Set<AnyCancellable>()

    private init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 600),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)

        window.title = NSLocalizedString("Preferences", bundle: L10n.bundle, comment: "Preferences window title")
        window.contentViewController = makeContentController()
        window.setContentSize(NSSize(width: 560, height: 600))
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

    private func makeContentController() -> NSViewController {
        NSHostingController(rootView: PreferencesView(viewModel: viewModel).appLocalized())
    }

    func show() {
        viewModel.reloadFromStorage()
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func languageDidChange() {
        guard let window else { return }
        let frame = window.frame
        window.title = NSLocalizedString("Preferences", bundle: L10n.bundle, comment: "Preferences window title")
        window.contentViewController = makeContentController()
        window.setFrame(frame, display: true)
    }
}
