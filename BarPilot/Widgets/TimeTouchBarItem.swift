import Cocoa

class TimeTouchBarItem: CustomButtonTouchBarItem {
    private let dateFormatter = DateFormatter()
    private var timer: Timer?

    init(identifier: NSTouchBarItem.Identifier, formatTemplate: String, timeZone: String? = nil, locale: String? = nil) {
        dateFormatter.dateFormat = formatTemplate
        if let locale, !locale.isEmpty {
            dateFormatter.locale = Locale(identifier: locale)
        }
        if let tzName = timeZone, !tzName.isEmpty {
            dateFormatter.timeZone = TimeZone(identifier: tzName) ?? TimeZone(abbreviation: tzName)
        }
        super.init(identifier: identifier, title: " ")
        image = IconLibrary.image(named: "clock")
        isBordered = false
        timer = Timer.widgetTimer(every: 1) { [weak self] in self?.updateTime() }
        updateTime()
    }

    deinit { timer?.invalidate() }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateTime() {
        let formatted = dateFormatter.string(from: Date())
        guard formatted != title else { return }
        title = formatted
    }
}
