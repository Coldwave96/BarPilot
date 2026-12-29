//
//  AIActionTouchBarItem.swift
//  BarPilot
//
//  Touch Bar button that runs a BYOK AI prompt on selected text (with clipboard fallback)
//  using the active AIProfile and streams results to AIFloatingPanel.
//

import AppKit

extension AIActionRunner {
    static let appShared = AIActionRunner(
        loadConfig: { AIProfileStore.shared.activeProfile.aiConfig }
    )
}

final class AIActionTouchBarItem: CustomButtonTouchBarItem {
    private let prompt: String
    private let iconName: String?

    init(identifier: NSTouchBarItem.Identifier, title: String, prompt: String, iconName: String?) {
        self.prompt = prompt
        self.iconName = iconName
        super.init(identifier: identifier, title: title)

        let symbolName = iconName.flatMap { $0.isEmpty ? nil : $0 } ?? "sparkles"
        image = IconLibrary.symbolImage(named: symbolName, pointSize: 15, weight: .regular)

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
