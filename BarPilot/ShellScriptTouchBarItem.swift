//
//  ShellScriptTouchBarItem.swift
//  BarPilot
//
//  Created by bobr on 08/08/2019.
//  Copyright © 2019 Anton Palgunov. All rights reserved.
//

import AppKit
import Foundation

class ShellScriptTouchBarItem: CustomButtonTouchBarItem {
    private let interval: TimeInterval
    private let source: String
    private let ansiHelper: AMR_ANSIEscapeHelper

    private struct ScriptResult: Decodable {
        var title: String?
        var image: Source?
    }

    init(identifier: NSTouchBarItem.Identifier, source: SourceProtocol, interval: TimeInterval) {
        self.interval = max(interval, 0.1)
        self.source = source.string ?? "echo No \"source\""
        let helper = AMR_ANSIEscapeHelper()
        helper.defaultStringColor = .white
        helper.font = NSFont.systemFont(ofSize: 15)
        self.ansiHelper = helper
        super.init(identifier: identifier, title: "⏳")
        showLoadingPlaceholder()

        DispatchQueue.shellScriptQueue.async { [weak self] in
            self?.refreshAndSchedule()
        }
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func refreshAndSchedule() {
        let scriptResult = execute(source)
        var rawTitle = scriptResult
        var decodedImage: NSImage?
        var isJSON = false

        if let result = try? JSONDecoder().decode(ScriptResult.self, from: Data(scriptResult.utf8)) {
            isJSON = true
            rawTitle = result.title ?? ""
            decodedImage = result.image?.image
        }

        let title = NSMutableAttributedString(
            attributedString: ansiHelper.attributedString(withANSIEscapedString: rawTitle) ?? NSAttributedString(string: "")
        )
        title.addAttributes([.baselineOffset: 1], range: NSRange(location: 0, length: title.length))
        let newBackgroundColor: NSColor? = title.length > 0
            ? title.attribute(.backgroundColor, at: 0, effectiveRange: nil) as? NSColor
            : nil

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.backgroundColor = newBackgroundColor
            self.attributedTitle = title
            if isJSON {
                self.image = decodedImage
            }
            self.hidesEmptyOutput = scriptResult.isEmpty
        }

        DispatchQueue.shellScriptQueue.asyncAfter(deadline: .now() + interval) { [weak self] in
            self?.refreshAndSchedule()
        }
    }

    private func execute(_ command: String) -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: Process.userShellPath)
        task.arguments = ["-c", command]

        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice

        do {
            try task.run()
        } catch {
            NSLog("BarPilot ShellScript: failed to run shell: %@", error.localizedDescription)
            return "error"
        }

        let timeoutWork = DispatchWorkItem { [weak task] in
            if task?.isRunning == true { task?.terminate() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: timeoutWork)
        defer { timeoutWork.cancel() }

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()

        var output = String(decoding: data, as: UTF8.self)
        if output.isEmpty && task.terminationStatus != 0 {
            return "error"
        }
        while output.last == "\n" {
            output.removeLast()
        }
        return output
    }
}

extension DispatchQueue {
    static let shellScriptQueue = DispatchQueue(label: "barpilot.shellscript")
}
