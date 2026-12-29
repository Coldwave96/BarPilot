//
//  UpNextScrubberTouchBarItem.swift
//  BarPilot
//
//  Created by Connor Meehan on 13/7/20.
//  Copyright © 2020 Anton Palgunov. All rights reserved.
//

import AppKit
import EventKit
import Foundation

class UpNextScrubberTouchBarItem: NSCustomTouchBarItem, TouchBarPreviewSource {
    private static let calendarBundleIdentifier = "com.apple.iCal"

    let previewChanges = PreviewChanges()
    var previewButtons: [CustomButtonTouchBarItem] { items }

    private let scrollView = NSScrollView()
    private let eventStore = EKEventStore()
    private var timer: Timer?
    private var changeObserver: NSObjectProtocol?
    private var hasPermission = false
    private var items: [UpNextItem] = []

    private let pastSearchCutoff: Double
    private let futureSearchCutoff: Double
    private let maxToShow: Int
    private let autoResize: Bool
    private var widthConstraint: NSLayoutConstraint?

    init(identifier: NSTouchBarItem.Identifier, interval: TimeInterval, from: Double, to: Double, maxToShow: Int, autoResize: Bool) {
        pastSearchCutoff = from * 3600
        futureSearchCutoff = to * 3600
        self.maxToShow = max(1, maxToShow)
        self.autoResize = autoResize

        super.init(identifier: identifier)
        view = scrollView

        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: eventStore,
            queue: .main
        ) { [weak self] _ in
            self?.updateView()
        }

        requestPermissionIfNeeded()

        timer = Timer.widgetTimer(every: max(15, interval)) { [weak self] in
            self?.updateView()
        }
        updateView()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        timer?.invalidate()
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
        }
    }

    private func requestPermissionIfNeeded() {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            if status == .fullAccess || status == .authorized {
                hasPermission = true
                return
            }
            eventStore.requestFullAccessToEvents { [weak self] granted, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.hasPermission = granted
                    if granted {
                        self.updateView()
                    } else {
                        NSLog("BarPilot: Calendar access not granted for UpNext widget.")
                    }
                }
            }
        } else {
            if status == .authorized {
                hasPermission = true
                return
            }
            eventStore.requestAccess(to: .event) { [weak self] granted, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.hasPermission = granted
                    if granted {
                        self.updateView()
                    } else {
                        NSLog("BarPilot: Calendar access not granted for UpNext widget.")
                    }
                }
            }
        }
    }

    private func updateView() {
        let upcomingEvents = fetchUpcomingEvents().sorted { $0.startDate < $1.startDate }
        items = upcomingEvents.prefix(maxToShow).enumerated().map { index, event in
            let item = UpNextItem(event: event, index: index)
            item.backgroundColor = backgroundColor(for: event.startDate)
            item.actions.append(ItemAction(trigger: .singleTap) {
                NSWorkspace.shared.launchApplication(bundleIdentifier: Self.calendarBundleIdentifier)
            })
            return item
        }
        reloadData()
        updateSize()
        previewChanges.send()
    }

    private func fetchUpcomingEvents() -> [UpNextEventModel] {
        guard hasPermission else { return [] }
        let start = Date(timeIntervalSinceNow: pastSearchCutoff)
        let end = Date(timeIntervalSinceNow: futureSearchCutoff)
        guard start <= end else { return [] }
        let calendars = eventStore.calendars(for: .event)
        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: calendars)
        return eventStore.events(matching: predicate).map {
            UpNextEventModel(id: $0.eventIdentifier, title: $0.title ?? "", startDate: $0.startDate)
        }
    }

    private func reloadData() {
        let stackView = NSStackView(views: items.compactMap(\.view))
        stackView.spacing = TouchBarMetrics.calendarSpacing
        stackView.orientation = .horizontal
        let visibleRect = scrollView.documentVisibleRect
        scrollView.documentView = stackView
        stackView.scroll(visibleRect.origin)
    }

    private func updateSize() {
        guard autoResize else { return }
        widthConstraint?.isActive = false
        let width = scrollView.documentView?.fittingSize.width ?? 0
        let constraint = scrollView.widthAnchor.constraint(equalToConstant: width)
        constraint.isActive = true
        widthConstraint = constraint
    }

    private func backgroundColor(for startDate: Date) -> NSColor? {
        let minutesUntilStart = startDate.timeIntervalSinceNow / 60
        if minutesUntilStart < 0 {
            return .systemBlue
        } else if minutesUntilStart < 30 {
            return .systemRed
        }
        return nil
    }
}

private struct UpNextEventModel {
    let id: String?
    let title: String
    let startDate: Date
}

private final class UpNextItem: CustomButtonTouchBarItem {
    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    init(event: UpNextEventModel, index: Int) {
        let timeString = Self.timeFormatter.string(from: event.startDate)
        let idSuffix = event.id ?? "\(index)-\(event.title)"
        let identifier = NSTouchBarItem.Identifier("com.coldwave96.BarPilot.iCalendarEvent.\(idSuffix)")
        super.init(identifier: identifier, title: "🗓 \(event.title) - \(timeString) ")
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
