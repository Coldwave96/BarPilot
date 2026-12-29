import AppKit
import Foundation

class AppleScriptTouchBarItem: CustomButtonTouchBarItem {
    private var script: NSAppleScript?
    private let interval: TimeInterval
    private let alternativeImages: [String: SourceProtocol]

    init(identifier: NSTouchBarItem.Identifier, source: SourceProtocol, interval: TimeInterval, alternativeImages: [String: SourceProtocol]) {
        self.interval = max(interval, 0.1)
        self.alternativeImages = alternativeImages
        super.init(identifier: identifier, title: "⏳")
        showLoadingPlaceholder()

        DispatchQueue.appleScriptQueue.async { [weak self] in
            guard let self else { return }
            guard let script = source.appleScript else {
                DispatchQueue.main.async { self.title = "no script" }
                return
            }
            self.script = script
            DispatchQueue.main.async { self.isBordered = false }

            var error: NSDictionary?
            guard script.compileAndReturnError(&error) else {
                #if DEBUG
                print(error?.description ?? "unknown error")
                #endif
                DispatchQueue.main.async { self.title = "error" }
                return
            }
            self.refreshAndSchedule()
        }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func refreshAndSchedule() {
        let scriptResult = execute()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.title = scriptResult
            self.hidesEmptyOutput = scriptResult.isEmpty
        }
        DispatchQueue.appleScriptQueue.asyncAfter(deadline: .now() + interval) { [weak self] in
            self?.refreshAndSchedule()
        }
    }

    private func updateIcon(iconLabel: String) {
        if let source = alternativeImages[iconLabel] {
            DispatchQueue.main.async { [weak self] in
                self?.image = source.image
            }
        } else {
            #if DEBUG
            print("Cannot find icon with label \"\(iconLabel)\"")
            #endif
        }
    }

    private func execute() -> String {
        guard let script else { return "" }
        var error: NSDictionary?
        let output = script.executeAndReturnError(&error)
        if let error {
            #if DEBUG
            print(error)
            #endif
            return "error"
        }
        if output.descriptorType == typeAEList {
            guard output.numberOfItems > 0 else { return "" }
            if output.numberOfItems > 1, let label = output.atIndex(2)?.stringValue {
                updateIcon(iconLabel: label)
            }
            return output.atIndex(1)?.stringValue ?? ""
        }
        return output.stringValue ?? ""
    }
}

extension DispatchQueue {
    static let appleScriptQueue = DispatchQueue(label: "barpilot.applescript")
}
