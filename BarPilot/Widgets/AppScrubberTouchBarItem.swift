//
//  AppScrubberTouchBarItem.swift
//  BarPilot
//
//  Created by Daniel Apatin on 18.04.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.

import Cocoa

class AppScrubberTouchBarItem: NSCustomTouchBarItem, TouchBarPreviewSource {
    let previewChanges = PreviewChanges()
    private let scrollView = NSScrollView()
    private let autoResize: Bool
    private var widthConstraint: NSLayoutConstraint?
    private let filter: NSRegularExpression?

    private var persistentAppIdentifiers: [String] = []
    private var runningAppsIdentifiers: Set<String> = []

    private var frontmostApplicationIdentifier: String? {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier
    }

    private var applications: [DockItem] = []
    private(set) var items: [DockBarItem] = []

    init(identifier: NSTouchBarItem.Identifier, autoResize: Bool = false, filter: NSRegularExpression? = nil) {
        self.filter = filter
        self.autoResize = autoResize
        super.init(identifier: identifier)
        view = scrollView

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(hardReloadItems), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(hardReloadItems), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(softReloadItems), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        persistentAppIdentifiers = AppSettings.dockPersistentAppIds
        hardReloadItems()
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func hardReloadItems() {
        applications = launchedApplications() + persistentDockApps()
        reloadData()
        softReloadItems()
        updateSize()
    }

    @objc private func softReloadItems() {
        let frontmostAppId = frontmostApplicationIdentifier
        let runningIds = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        for barItem in items {
            let bundleId = barItem.dockItem.bundleIdentifier
            barItem.isRunning = runningIds.contains(bundleId)
            barItem.isFrontmost = frontmostAppId == bundleId
        }
        previewChanges.send()
    }

    private func updateSize() {
        guard autoResize else { return }
        widthConstraint?.isActive = false
        let width = scrollView.documentView?.fittingSize.width ?? 0
        let constraint = scrollView.widthAnchor.constraint(equalToConstant: width)
        constraint.isActive = true
        widthConstraint = constraint
    }

    private func reloadData() {
        items = applications.map { createAppButton(for: $0) }
        let stackView = NSStackView(views: items.compactMap(\.view))
        stackView.spacing = TouchBarMetrics.stackSpacing
        stackView.orientation = .horizontal
        let visibleRect = scrollView.documentVisibleRect
        scrollView.documentView = stackView
        stackView.scroll(visibleRect.origin)
    }

    private func createAppButton(for app: DockItem) -> DockBarItem {
        let item = DockBarItem(app)
        item.isBordered = false
        item.actions.append(contentsOf: [
            ItemAction(trigger: .singleTap) { [weak self] in
                self?.switchToApp(app: app)
            },
            ItemAction(trigger: .longTap) { [weak self] in
                self?.togglePersistentApp(item: app)
            },
        ])
        item.killAppClosure = { [weak self] in
            self?.killApp(item: app)
        }
        return item
    }

    private func switchToApp(app: DockItem) {
        NSWorkspace.shared.launchApplication(bundleIdentifier: app.bundleIdentifier)
        softReloadItems()
    }

    private func killApp(item: DockItem) {
        guard let pid = item.pid, let app = NSRunningApplication(processIdentifier: pid) else { return }
        if !app.terminate() {
            app.forceTerminate()
        }
        hardReloadItems()
    }

    private func togglePersistentApp(item: DockItem) {
        if let index = persistentAppIdentifiers.firstIndex(of: item.bundleIdentifier) {
            persistentAppIdentifiers.remove(at: index)
            hardReloadItems()
        } else {
            persistentAppIdentifiers.append(item.bundleIdentifier)
        }
        AppSettings.dockPersistentAppIds = persistentAppIdentifiers
    }

    private func launchedApplications() -> [DockItem] {
        runningAppsIdentifiers = []
        var result: [DockItem] = []
        for app in NSWorkspace.shared.runningApplications {
            guard app.activationPolicy == .regular,
                  let bundleIdentifier = app.bundleIdentifier else { continue }
            if let filter, let name = app.localizedName,
               filter.numberOfMatches(in: name, range: NSRange(name.startIndex..., in: name)) == 0 {
                continue
            }
            runningAppsIdentifiers.insert(bundleIdentifier)
            result.append(DockItem(
                bundleIdentifier: bundleIdentifier,
                icon: app.icon ?? icon(forBundleIdentifier: bundleIdentifier),
                pid: app.processIdentifier
            ))
        }
        return result
    }

    private func icon(forBundleIdentifier bundleIdentifier: String) -> NSImage {
        if let appPath = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier)?.path {
            return NSWorkspace.shared.icon(forFile: appPath)
        }
        let genericIcon = NSImage(contentsOfFile: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericDocumentIcon.icns")
        return genericIcon ?? NSImage(size: .zero)
    }

    private func persistentDockApps() -> [DockItem] {
        persistentAppIdentifiers
            .filter { !runningAppsIdentifiers.contains($0) }
            .map { DockItem(bundleIdentifier: $0, icon: icon(forBundleIdentifier: $0)) }
    }
}

struct DockItem {
    let bundleIdentifier: String
    let icon: NSImage
    let pid: Int32?

    init(bundleIdentifier: String, icon: NSImage, pid: Int32? = nil) {
        self.bundleIdentifier = bundleIdentifier
        self.icon = icon
        self.pid = pid
    }
}

class DockBarItem: CustomButtonTouchBarItem {
    let dotView = NSView(frame: .zero)
    let dockItem: DockItem
    private var killGestureRecognizer: LongPressGestureRecognizer!
    var killAppClosure: () -> Void = {}

    var isRunning = false {
        didSet {
            killGestureRecognizer.isEnabled = isRunning
            redrawDotView()
        }
    }

    var isFrontmost = false {
        didSet {
            redrawDotView()
        }
    }

    init(_ app: DockItem) {
        self.dockItem = app
        super.init(identifier: .init(app.bundleIdentifier), title: "")
        dotView.wantsLayer = true
        dotView.layer?.cornerRadius = 1.5

        let sizedIcon = app.icon.copy() as? NSImage ?? app.icon
        sizedIcon.size = NSSize(width: TouchBarMetrics.dockIcon, height: TouchBarMetrics.dockIcon)
        image = sizedIcon

        killGestureRecognizer = LongPressGestureRecognizer(target: self, action: #selector(handleKillLongPress))
        killGestureRecognizer.allowedTouchTypes = .direct
        killGestureRecognizer.recognizeTimeout = 1.5
        killGestureRecognizer.minimumPressDuration = 1.5
        killGestureRecognizer.isEnabled = isRunning

        finishViewConfiguration = { [weak self] in
            guard let self else { return }
            if self.dotView.superview !== self.view {
                self.view.addSubview(self.dotView)
            }
            if !self.view.gestureRecognizers.contains(self.killGestureRecognizer) {
                self.view.addGestureRecognizer(self.killGestureRecognizer)
            }
            self.redrawDotView()
        }
        finishViewConfiguration()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func redrawDotView() {
        dotView.layer?.backgroundColor = isRunning ? NSColor.white.cgColor : NSColor.clear.cgColor
        dotView.frame.size = NSSize(width: isFrontmost ? TouchBarMetrics.dockIcon - 14 : 3, height: 3)
        dotView.setFrameOrigin(NSPoint(x: 18 - dotView.frame.width / 2, y: TouchBarMetrics.dockIcon - 5))
    }

    @objc private func handleKillLongPress() {
        killAppClosure()
    }
}
