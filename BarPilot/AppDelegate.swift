//
//  AppDelegate.swift
//  BarPilot
//
//  Created by Anton Palgunov on 16/03/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Cocoa
import ServiceManagement
import UniformTypeIdentifiers

@NSApplicationMain
class AppDelegate: NSObject, NSApplicationDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var isBlockedApp: Bool = false

    private var fileSystemSource: DispatchSourceFileSystemObject?
    private let configWatchQueue = DispatchQueue(label: "com.coldwave96.BarPilot.configWatch")
    private var toggleBlacklistMenuItem: NSMenuItem?
    private lazy var legacyLaunchAtLoginController = LaunchAtLoginController()

    private static func appIconImage() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return NSImage(named: "AppIcon") ?? NSApp.applicationIconImage
    }

    func applicationDidFinishLaunching(_: Notification) {
        L10n.configure()
        if let icon = Self.appIconImage() {
            NSApp.applicationIconImage = icon
        }
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeRetainedValue() as NSString: true] as NSDictionary)
        DoNotDisturb.startObserving()
        StatusBusServer.shared.start()

        TouchBarController.shared.setupControlStripPresence()

        if let button = statusItem.button {
            button.image = BarPilotMark.goggles
            button.setAccessibilityLabel("BarPilot")
        }
        createMenu()

        reloadOnDefaultConfigChanged()

        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateIsBlockedApp), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateIsBlockedApp), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(updateIsBlockedApp), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(languageDidChange(_:)), name: L10n.languageDidChange, object: nil)
    }

    @objc func selectLanguage(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String, let language = AppLanguage(rawValue: raw) else { return }
        AppSettings.language = language
    }

    @objc private func languageDidChange(_: Notification) {
        createMenu()
    }

    private func languageMenuItem() -> NSMenuItem {
        let submenu = NSMenu()
        for language in AppLanguage.allCases {
            let item = NSMenuItem(title: language.title, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.rawValue
            item.state = AppSettings.language == language ? .on : .off
            submenu.addItem(item)
            if language == .system { submenu.addItem(NSMenuItem.separator()) }
        }
        let item = NSMenuItem(title: NSLocalizedString("Language", bundle: L10n.bundle, comment: "Status menu: app language submenu"), action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    func applicationShouldTerminate(_: NSApplication) -> NSApplication.TerminateReply {
        CustomizerWindowController.confirmTermination()
    }

    func applicationWillTerminate(_: Notification) {
        fileSystemSource?.cancel()
        fileSystemSource = nil
        StatusBusServer.shared.stop()
    }

    @objc func updateIsBlockedApp() {
        let nextBlocked = TouchBarController.shared.frontmostApplicationIdentifier.map {
            AppSettings.blacklistedAppIds.contains($0)
        } ?? false
        guard nextBlocked != isBlockedApp else { return }
        isBlockedApp = nextBlocked
        toggleBlacklistMenuItem?.state = isBlockedApp ? .on : .off
    }

    @objc func openPreferencesWindow(_: Any?) {
        PreferencesWindowController.shared.show()
    }

    @objc func openCustomizer(_: Any?) {
        CustomizerWindowController.shared.show()
    }

    @objc func openPreferences(_: Any?) {
        NSWorkspace.shared.open(AppPaths.standardPresetURL)
    }

    @objc func toggleControlStrip(_ item: NSMenuItem) {
        item.state = item.state == .on ? .off : .on
        AppSettings.showControlStripState = item.state == .off
        TouchBarController.shared.resetControlStrip()
    }

    @objc func toggleBlackListedApp(_: Any?) {
        if let appIdentifier = TouchBarController.shared.frontmostApplicationIdentifier {
            if let index = TouchBarController.shared.blacklistAppIdentifiers.firstIndex(of: appIdentifier) {
                TouchBarController.shared.blacklistAppIdentifiers.remove(at: index)
            } else {
                TouchBarController.shared.blacklistAppIdentifiers.append(appIdentifier)
            }
            
            AppSettings.blacklistedAppIds = TouchBarController.shared.blacklistAppIdentifiers
            TouchBarController.shared.updateActiveApp()
            updateIsBlockedApp()
        }
    }

    @objc func toggleHapticFeedback(_ item: NSMenuItem) {
        item.state = item.state == .on ? .off : .on
        AppSettings.hapticFeedbackState = item.state == .on
    }

    @objc func toggleMultitouch(_ item: NSMenuItem) {
        item.state = item.state == .on ? .off : .on
        AppSettings.multitouchGestures = item.state == .on
        TouchBarController.shared.basicView?.legacyGesturesEnabled = item.state == .on
    }

    @objc func openPreset(_: Any?) {
        let dialog = NSOpenPanel()

        dialog.title = NSLocalizedString("Choose a items.json file", bundle: L10n.bundle, comment: "Open preset panel title")
        dialog.showsResizeIndicator = true
        dialog.showsHiddenFiles = true
        dialog.canChooseDirectories = false
        dialog.canCreateDirectories = false
        dialog.allowsMultipleSelection = false
        dialog.allowedContentTypes = [UTType.json]
        dialog.directoryURL = AppPaths.supportDirectoryURL

        if dialog.runModal() == .OK, let path = dialog.url?.path {
            TouchBarController.shared.reloadPreset(path: path)
        }
    }

    @objc func toggleStartAtLogin(_: Any?) {
        if #available(macOS 13.0, *) {
            // SMAppService replaces the LSSharedFileList login-item API (macOS 13+).
            let service = SMAppService.mainApp
            do {
                switch service.status {
                case .enabled:
                    try service.unregister()
                case .requiresApproval:
                    // Registered but disabled by the user in System Settings: send them there.
                    SMAppService.openSystemSettingsLoginItems()
                default:
                    try service.register()
                }
            } catch {
                NSLog("BarPilot: changing launch-at-login failed: \(error)")
            }
        } else {
            // macOS 12 (deployment target): legacy LSSharedFileList controller.
            let controller = legacyLaunchAtLoginController
            controller.setLaunchAtLogin(!controller.launchAtLogin, for: URL(fileURLWithPath: Bundle.main.bundlePath))
        }
        createMenu()
    }

    private var launchAtLoginState: NSControl.StateValue {
        if #available(macOS 13.0, *) {
            switch SMAppService.mainApp.status {
            case .enabled: return .on
            case .requiresApproval: return .mixed
            default: return .off
            }
        }
        return legacyLaunchAtLoginController.launchAtLogin ? .on : .off
    }

    @objc func showAbout(_: Any?) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let textAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: paragraph
        ]
        let credits = NSMutableAttributedString(string: "Developer: Coldwave96\nBased on MTMR (MIT License)\n", attributes: textAttributes)
        let link = URL(string: "https://github.com/Coldwave96/BarPilot")!
        var linkAttributes = textAttributes
        linkAttributes[.link] = link
        credits.append(NSAttributedString(string: link.absoluteString, attributes: linkAttributes))

        var options: [NSApplication.AboutPanelOptionKey: Any] = [
            .applicationName: "BarPilot",
            .applicationVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0",
            .version: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1",
            .credits: credits
        ]
        if let icon = Self.appIconImage() {
            options[.applicationIcon] = icon
        }
        NSApp.orderFrontStandardAboutPanel(options: options)
        NSApp.activate(ignoringOtherApps: true)
    }

    func createMenu() {
        let menu = NSMenu()
        let about = menu.addItem(withTitle: NSLocalizedString("About BarPilot", bundle: L10n.bundle, comment: "Status menu"), action: #selector(showAbout(_:)), keyEquivalent: "")
        about.target = self
        menu.addItem(.separator())

        let startAtLogin = NSMenuItem(title: NSLocalizedString("Start at login", bundle: L10n.bundle, comment: "Status menu"), action: #selector(toggleStartAtLogin(_:)), keyEquivalent: "L")
        startAtLogin.target = self
        startAtLogin.state = launchAtLoginState

        let toggleBlackList = NSMenuItem(title: NSLocalizedString("Toggle current app in blacklist", bundle: L10n.bundle, comment: "Status menu"), action: #selector(toggleBlackListedApp(_:)), keyEquivalent: "B")
        toggleBlackList.target = self
        toggleBlackList.state = isBlockedApp ? .on : .off
        toggleBlacklistMenuItem = toggleBlackList

        let hideControlStrip = NSMenuItem(title: NSLocalizedString("Hide Control Strip", bundle: L10n.bundle, comment: "Status menu"), action: #selector(toggleControlStrip(_:)), keyEquivalent: "T")
        hideControlStrip.target = self
        hideControlStrip.state = AppSettings.showControlStripState ? .off : .on

        let hapticFeedback = NSMenuItem(title: NSLocalizedString("Haptic Feedback", bundle: L10n.bundle, comment: "Status menu"), action: #selector(toggleHapticFeedback(_:)), keyEquivalent: "H")
        hapticFeedback.target = self
        hapticFeedback.state = AppSettings.hapticFeedbackState ? .on : .off

        let multitouchGestures = NSMenuItem(title: NSLocalizedString("Volume/Brightness gestures", bundle: L10n.bundle, comment: "Status menu"), action: #selector(toggleMultitouch(_:)), keyEquivalent: "")
        multitouchGestures.target = self
        multitouchGestures.state = AppSettings.multitouchGestures ? .on : .off

        let settingSeparator = NSMenuItem(title: NSLocalizedString("Settings", bundle: L10n.bundle, comment: "Status menu section header"), action: nil, keyEquivalent: "")
        settingSeparator.isEnabled = false

        let prefs = menu.addItem(withTitle: NSLocalizedString("Preferences…", bundle: L10n.bundle, comment: "Status menu"), action: #selector(openPreferencesWindow(_:)), keyEquivalent: ",")
        prefs.target = self
        let customizerItem = menu.addItem(withTitle: NSLocalizedString("Customize Touch Bar…", bundle: L10n.bundle, comment: "Status menu"), action: #selector(openCustomizer(_:)), keyEquivalent: "K")
        customizerItem.target = self
        let editPresetItem = menu.addItem(withTitle: NSLocalizedString("Edit Preset File…", bundle: L10n.bundle, comment: "Status menu"), action: #selector(openPreferences(_:)), keyEquivalent: "")
        editPresetItem.target = self
        let openPresetItem = menu.addItem(withTitle: NSLocalizedString("Open preset", bundle: L10n.bundle, comment: "Status menu"), action: #selector(openPreset(_:)), keyEquivalent: "O")
        openPresetItem.target = self

        menu.addItem(NSMenuItem.separator())
        menu.addItem(settingSeparator)
        menu.addItem(hapticFeedback)
        menu.addItem(hideControlStrip)
        menu.addItem(toggleBlackList)
        menu.addItem(startAtLogin)
        menu.addItem(multitouchGestures)
        menu.addItem(languageMenuItem())
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: NSLocalizedString("Quit", bundle: L10n.bundle, comment: "Status menu"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    func reloadOnDefaultConfigChanged() {
        fileSystemSource?.cancel()
        fileSystemSource = nil

        let path = standardConfigPath
        let fd = open(path, O_EVTONLY)
        guard fd >= 0 else {
            NSLog("BarPilot: unable to watch preset file at %@", path)
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .delete, .rename],
            queue: configWatchQueue
        )

        source.setEventHandler { [weak self, weak source] in
            let flags = source?.data ?? []
            DispatchQueue.main.async {
                TouchBarController.shared.scheduleReload(path: path)
                if flags.contains(.delete) || flags.contains(.rename) {
                    self?.reloadOnDefaultConfigChanged()
                }
            }
        }

        source.setCancelHandler {
            close(fd)
        }

        fileSystemSource = source
        source.resume()
    }
}

