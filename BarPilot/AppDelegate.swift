//
//  AppDelegate.swift
//  BarPilot
//
//  Created by Anton Palgunov on 16/03/2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Cocoa
import ServiceManagement

@NSApplicationMain
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    var isBlockedApp: Bool = false

    private var fileSystemSource: DispatchSourceFileSystemObject?
    private let configWatchQueue = DispatchQueue(label: "com.coldwave96.BarPilot.configWatch")
    private var petSubmenu: NSMenu?
    private var aiProfileSubmenu: NSMenu?
    private var startAtLoginMenuItem: NSMenuItem?
    private var hapticMenuItem: NSMenuItem?
    private var hideControlStripMenuItem: NSMenuItem?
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

    @objc func reloadConfiguration(_: Any?) {
        TouchBarController.shared.reloadStandardConfig()
    }

    @objc func selectPetSpecies(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String,
              let species = PetSpecies(rawValue: raw) else { return }
        PetPreferences.species = species
    }

    @objc func resetPetToIdle(_: Any?) {
        StatusBusStore.shared.resetToIdle()
    }

    @objc private func selectPetAccessory(_ item: NSMenuItem) {
        guard let accessory = item.representedObject as? PetAccessory else { return }
        PetCollection.shared.equip(accessory)
    }

    @objc func selectAIProfile(_ item: NSMenuItem) {
        guard let profileID = item.representedObject as? String else { return }
        _ = AIProfileStore.shared.selectProfile(id: profileID)
    }

    @objc func copyZshHook(_: Any?) {
        HookIntegrations.copyZshHook()
    }

    @objc func copyAgentHook(_ item: NSMenuItem) {
        guard let raw = item.representedObject as? String,
              let target = AIAgentHookTarget(rawValue: raw) else { return }
        HookIntegrations.copyAgentHook(for: target)
    }

    @objc func copySocketTestCommand(_: Any?) {
        HookIntegrations.copySocketTestCommand()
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

    private func petMenuItem() -> NSMenuItem {
        let submenu = NSMenu()
        for species in PetSpecies.allCases {
            let item = NSMenuItem(title: species.localizedName, action: #selector(selectPetSpecies(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = species.rawValue
            item.image = PilotPetRenderer.previewImage(species: species, size: NSSize(width: 16, height: 16))
            item.state = PetPreferences.species == species ? .on : .off
            submenu.addItem(item)
        }
        submenu.addItem(.separator())
        let accessories = NSMenu()
        accessories.autoenablesItems = false
        for accessory in PetAccessory.allCases {
            let item = accessories.addItem(withTitle: "", action: #selector(selectPetAccessory(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = accessory
        }
        updatePetAccessoriesMenu(accessories)
        let collectionItem = NSMenuItem(title: L10n.tr("Accessories"), action: nil, keyEquivalent: "")
        collectionItem.submenu = accessories
        submenu.addItem(collectionItem)

        let bluetoothOutputItem = submenu.addItem(withTitle: L10n.tr("Show Bluetooth Audio Output"), action: #selector(togglePetBluetoothOutput(_:)), keyEquivalent: "")
        bluetoothOutputItem.target = self

        let resetItem = NSMenuItem(title: NSLocalizedString("Reset Pet to Idle", bundle: L10n.bundle, comment: "Status menu"), action: #selector(resetPetToIdle(_:)), keyEquivalent: "")
        resetItem.target = self
        submenu.addItem(resetItem)
        petSubmenu = submenu

        let parent = NSMenuItem(title: NSLocalizedString("Pet", bundle: L10n.bundle, comment: "Status menu submenu"), action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    @objc private func togglePetBluetoothOutput(_: NSMenuItem) {
        PetPreferences.showsBluetoothOutput.toggle()
    }

    private func updatePetAccessoriesMenu(_ menu: NSMenu) {
        let collection = PetCollection.shared
        for item in menu.items {
            guard let accessory = item.representedObject as? PetAccessory else { continue }
            let isUnlocked = collection.isUnlocked(accessory)
            item.title = accessory.menuTitle(isUnlocked: isUnlocked)
            item.isEnabled = isUnlocked
            item.state = collection.wornAccessory == accessory ? .on : .off
        }
    }

    private func rebuildAIProfileSubmenu(_ submenu: NSMenu) {
        submenu.removeAllItems()
        let activeID = AIProfileStore.shared.activeProfile.id
        for profile in AIProfileStore.shared.loadProfiles() {
            let item = NSMenuItem(title: profile.name, action: #selector(selectAIProfile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = profile.id
            item.state = profile.id == activeID ? .on : .off
            submenu.addItem(item)
        }
    }

    private func aiProfileMenuItem() -> NSMenuItem {
        let submenu = NSMenu()
        rebuildAIProfileSubmenu(submenu)
        aiProfileSubmenu = submenu

        let parent = NSMenuItem(title: NSLocalizedString("AI Profile", bundle: L10n.bundle, comment: "Status menu submenu"), action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    private func copyHookMenuItem() -> NSMenuItem {
        let submenu = NSMenu()

        let zshTitle = "\(L10n.tr("zsh Hook")) (~/.zshrc)"
        let zshItem = NSMenuItem(title: zshTitle, action: #selector(copyZshHook(_:)), keyEquivalent: "")
        zshItem.target = self
        submenu.addItem(zshItem)

        submenu.addItem(.separator())

        for target in AIAgentHookTarget.allCases {
            let item = NSMenuItem(title: "\(target.displayName) (\(target.configPath))", action: #selector(copyAgentHook(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = target.rawValue
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        let testItem = NSMenuItem(title: NSLocalizedString("Copy Test Command", bundle: L10n.bundle, comment: "Status menu"), action: #selector(copySocketTestCommand(_:)), keyEquivalent: "")
        testItem.target = self
        submenu.addItem(testItem)

        let parent = NSMenuItem(title: NSLocalizedString("Copy Hook", bundle: L10n.bundle, comment: "Status menu submenu"), action: nil, keyEquivalent: "")
        parent.submenu = submenu
        return parent
    }

    func menuWillOpen(_: NSMenu) {
        if let petSubmenu {
            let current = PetPreferences.species
            for item in petSubmenu.items {
                if let raw = item.representedObject as? String, let species = PetSpecies(rawValue: raw) {
                    item.state = species == current ? .on : .off
                } else if item.action == #selector(togglePetBluetoothOutput(_:)) {
                    item.state = PetPreferences.showsBluetoothOutput ? .on : .off
                } else if let accessories = item.submenu {
                    updatePetAccessoriesMenu(accessories)
                }
            }
        }
        if let aiProfileSubmenu {
            rebuildAIProfileSubmenu(aiProfileSubmenu)
        }
        startAtLoginMenuItem?.state = launchAtLoginState
        hapticMenuItem?.state = AppSettings.hapticFeedbackState ? .on : .off
        hideControlStripMenuItem?.state = AppSettings.showControlStripState ? .off : .on
        toggleBlacklistMenuItem?.state = isBlockedApp ? .on : .off
    }

    func createMenu() {
        let menu = NSMenu()
        menu.delegate = self

        // Section 1: Core actions
        let prefs = menu.addItem(withTitle: NSLocalizedString("Preferences…", bundle: L10n.bundle, comment: "Status menu"), action: #selector(openPreferencesWindow(_:)), keyEquivalent: ",")
        prefs.target = self
        let customizerItem = menu.addItem(withTitle: NSLocalizedString("Customize Touch Bar…", bundle: L10n.bundle, comment: "Status menu"), action: #selector(openCustomizer(_:)), keyEquivalent: "K")
        customizerItem.target = self
        let reloadItem = menu.addItem(withTitle: NSLocalizedString("Reload Configuration", bundle: L10n.bundle, comment: "Status menu"), action: #selector(reloadConfiguration(_:)), keyEquivalent: "r")
        reloadItem.target = self

        menu.addItem(.separator())

        // Section 2: BarPilot quick submenus
        menu.addItem(petMenuItem())
        menu.addItem(aiProfileMenuItem())
        menu.addItem(copyHookMenuItem())

        menu.addItem(.separator())

        // Section 3: Quick toggles & language
        let startAtLogin = NSMenuItem(title: NSLocalizedString("Start at login", bundle: L10n.bundle, comment: "Status menu"), action: #selector(toggleStartAtLogin(_:)), keyEquivalent: "L")
        startAtLogin.target = self
        startAtLogin.state = launchAtLoginState
        startAtLoginMenuItem = startAtLogin

        let hapticFeedback = NSMenuItem(title: NSLocalizedString("Haptic Feedback", bundle: L10n.bundle, comment: "Status menu"), action: #selector(toggleHapticFeedback(_:)), keyEquivalent: "H")
        hapticFeedback.target = self
        hapticFeedback.state = AppSettings.hapticFeedbackState ? .on : .off
        hapticMenuItem = hapticFeedback

        let hideControlStrip = NSMenuItem(title: NSLocalizedString("Hide Control Strip", bundle: L10n.bundle, comment: "Status menu"), action: #selector(toggleControlStrip(_:)), keyEquivalent: "T")
        hideControlStrip.target = self
        hideControlStrip.state = AppSettings.showControlStripState ? .off : .on
        hideControlStripMenuItem = hideControlStrip

        let toggleBlackList = NSMenuItem(title: NSLocalizedString("Toggle current app in blacklist", bundle: L10n.bundle, comment: "Status menu"), action: #selector(toggleBlackListedApp(_:)), keyEquivalent: "B")
        toggleBlackList.target = self
        toggleBlackList.state = isBlockedApp ? .on : .off
        toggleBlacklistMenuItem = toggleBlackList

        menu.addItem(startAtLogin)
        menu.addItem(hapticFeedback)
        menu.addItem(hideControlStrip)
        menu.addItem(toggleBlackList)
        menu.addItem(languageMenuItem())

        menu.addItem(.separator())

        // Section 4: Footer
        let about = menu.addItem(withTitle: NSLocalizedString("About BarPilot", bundle: L10n.bundle, comment: "Status menu"), action: #selector(showAbout(_:)), keyEquivalent: "")
        about.target = self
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

