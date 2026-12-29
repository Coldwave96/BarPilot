//
//  AIActionTouchBarItem.swift
//  BarPilot
//
//  Touch Bar button that runs a BYOK AI prompt on clipboard text and streams results
//  to AIFloatingPanel.
//

import AppKit

extension AIConfig {
    static var current: AIConfig {
        AIConfig(
            baseURL: AppSettings.aiBaseURL,
            model: AppSettings.aiModel,
            systemPrompt: AppSettings.aiSystemPrompt
        )
    }
}

extension AIActionRunner {
    static let appShared = AIActionRunner(loadConfig: { AIConfig.current })
}

final class AIActionTouchBarItem: CustomButtonTouchBarItem {
    private let prompt: String
    private let iconName: String?

    init(identifier: NSTouchBarItem.Identifier, title: String, prompt: String, iconName: String?) {
        self.prompt = prompt
        self.iconName = iconName
        super.init(identifier: identifier, title: title)

        let symbolName = iconName.flatMap { $0.isEmpty ? nil : $0 } ?? "sparkles"
        if let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: title) {
            symbol.isTemplate = true
            image = symbol.withSymbolConfiguration(.init(pointSize: 15, weight: .regular)) ?? symbol
        }

        actions.append(ItemAction(trigger: .singleTap) { [weak self] in
            guard let self else { return }
            let actionTitle = self.title.isEmpty ? title : self.title
            AIActionRunner.appShared.run(title: actionTitle, prompt: self.prompt, iconName: self.iconName)
        })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
