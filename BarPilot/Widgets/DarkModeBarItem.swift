import AppKit
import Foundation

class DarkModeBarItem: CustomButtonTouchBarItem {
    private var themeObserver: NSObjectProtocol?
    private var lastRenderedState: Bool?

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")
        isBordered = false
        setWidth(value: 24)

        actions.append(ItemAction(trigger: .singleTap) { [weak self] in self?.toggleDarkMode() })

        themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh()
        }

        refresh()
    }

    deinit {
        if let themeObserver {
            DistributedNotificationCenter.default().removeObserver(themeObserver)
        }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func toggleDarkMode() {
        let next = !Self.isDarkModeEnabled
        DispatchQueue.appleScriptQueue.async { [weak self] in
            let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(next)"
            _ = NSAppleScript(source: script)?.executeAndReturnError(nil)
            DispatchQueue.main.async {
                self?.refresh()
            }
        }
    }

    private static var isDarkModeEnabled: Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    private func refresh() {
        let enabled = Self.isDarkModeEnabled
        guard enabled != lastRenderedState else { return }
        lastRenderedState = enabled
        image = IconLibrary.image(named: enabled ? "dark-mode-on" : "dark-mode-off")
    }
}
