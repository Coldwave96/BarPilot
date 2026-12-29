//
//  PilotPetTouchBarItem.swift
//  BarPilot
//
//  Touch Bar item showing the animated pixel pilot cat driven by StatusBusStore,
//  with app activation and built-in 25-minute Pomodoro timer.
//

import AppKit
import Combine

final class PilotPetTouchBarItem: NSCustomTouchBarItem, TouchBarPreviewSource {
    static let defaultWidth: CGFloat = 90
    let previewChanges = PreviewChanges()

    let petView: PilotPetView

    init(identifier: NSTouchBarItem.Identifier, store: StatusBusStore = .shared) {
        petView = PilotPetView(store: store)
        super.init(identifier: identifier)
        petView.onPreviewChange = { [weak self] in
            self?.previewChanges.send()
        }
        view = petView
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func previewTap(at _: NSPoint) {
        petView.handleTap()
    }
}

final class PilotPetView: NSView {
    var onPreviewChange: (() -> Void)?

    private let store: StatusBusStore
    private let spriteView = PilotPetSpriteView()
    private let labelField = NSTextField(labelWithString: "25:00")
    private let tapButton = NSButton()

    private var snapshot: StatusBusSnapshot = .idle
    private var pomodoro = PilotPetPomodoro()
    private var pomodoroCompletionWork: DispatchWorkItem?
    private var frameIndex = 0
    private var frameTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var occlusionObserver: NSObjectProtocol?

    private var isScreenAwake = true
    private var isSessionActive = true
    private var isInWindow = false
    private var isWindowVisible = false

    var isAnimating: Bool { frameTimer != nil }
    var currentPomodoro: PilotPetPomodoro { pomodoro }
    var displayedText: String { labelField.stringValue }
    var shouldAnimate: Bool {
        isInWindow && isWindowVisible && isScreenAwake && isSessionActive && !isHiddenOrHasHiddenAncestor
    }

    init(store: StatusBusStore = .shared) {
        self.store = store
        super.init(frame: NSRect(x: 0, y: 0, width: PilotPetTouchBarItem.defaultWidth, height: 30))
        setupViews()
        observeWorkspace()
        observeStore()
        renderCurrentState()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupViews() {
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.borderWidth = 1
        layer?.backgroundColor = NSColor(white: 1, alpha: 0.14).cgColor
        layer?.borderColor = PilotPetRenderer.accentColor(for: .idle).cgColor

        spriteView.translatesAutoresizingMaskIntoConstraints = false
        labelField.translatesAutoresizingMaskIntoConstraints = false
        labelField.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        labelField.alignment = .left
        labelField.lineBreakMode = .byTruncatingTail
        labelField.maximumNumberOfLines = 1
        labelField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        tapButton.translatesAutoresizingMaskIntoConstraints = false
        tapButton.title = ""
        tapButton.isBordered = false
        tapButton.setButtonType(.momentaryChange)
        tapButton.focusRingType = .none
        tapButton.target = self
        tapButton.action = #selector(handleTap)

        addSubview(spriteView)
        addSubview(labelField)
        addSubview(tapButton)

        let defaultWidth = widthAnchor.constraint(equalToConstant: PilotPetTouchBarItem.defaultWidth)
        defaultWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            defaultWidth,
            spriteView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            spriteView.centerYAnchor.constraint(equalTo: centerYAnchor),
            spriteView.widthAnchor.constraint(equalToConstant: 24),
            spriteView.heightAnchor.constraint(equalToConstant: 24),
            labelField.leadingAnchor.constraint(equalTo: spriteView.trailingAnchor, constant: 4),
            labelField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -5),
            labelField.centerYAnchor.constraint(equalTo: centerYAnchor),
            tapButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            tapButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            tapButton.topAnchor.constraint(equalTo: topAnchor),
            tapButton.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    private func observeStore() {
        store.publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] next in
                guard let self else { return }
                let stateChanged = next.state != self.snapshot.state
                self.snapshot = next
                if stateChanged {
                    self.frameIndex = 0
                }
                self.renderCurrentState()
                if stateChanged {
                    self.updateAnimationTimer()
                }
                self.onPreviewChange?()
            }
            .store(in: &cancellables)
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.setScreenAwake(false)
            }
        )
        workspaceObservers.append(
            center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.setScreenAwake(true)
            }
        )
        workspaceObservers.append(
            center.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.setSessionActive(false)
            }
        )
        workspaceObservers.append(
            center.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.setSessionActive(true)
            }
        )
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
            self.occlusionObserver = nil
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else {
            isInWindow = false
            isWindowVisible = false
            updateAnimationTimer()
            return
        }

        isInWindow = true
        isWindowVisible = window.occlusionState.contains(.visible)
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self, weak window] _ in
            guard let self, let window else { return }
            self.setWindowOcclusionVisible(window.occlusionState.contains(.visible))
        }
        updateAnimationTimer()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateAnimationTimer()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateAnimationTimer()
    }

    // Internal hooks for deterministic 0 FPS unit tests.
    func setScreenAwake(_ awake: Bool) {
        isScreenAwake = awake
        updateAnimationTimer()
    }

    func setSessionActive(_ active: Bool) {
        isSessionActive = active
        updateAnimationTimer()
    }

    func setWindowOcclusionVisible(_ visible: Bool) {
        isWindowVisible = visible
        updateAnimationTimer()
    }

    func attachForTesting(inWindow: Bool, visible: Bool) {
        isInWindow = inWindow
        isWindowVisible = visible
        updateAnimationTimer()
    }

    @objc func handleTap() {
        if let appId = snapshot.app, !appId.isEmpty {
            activateApplication(bundleIdentifier: appId)
            return
        }

        if snapshot.state == .idle {
            pomodoro.toggle()
            schedulePomodoroCompletionIfNeeded()
            renderCurrentState()
            onPreviewChange?()
        }
    }

    private func schedulePomodoroCompletionIfNeeded() {
        pomodoroCompletionWork?.cancel()
        pomodoroCompletionWork = nil
        guard case let .running(endDate) = pomodoro.phase else { return }
        let delay = max(0, endDate.timeIntervalSinceNow)
        let work = DispatchWorkItem { [weak self] in
            self?.handlePomodoroTick()
        }
        pomodoroCompletionWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func handlePomodoroTick() {
        if pomodoro.tick() {
            pomodoroCompletionWork?.cancel()
            pomodoroCompletionWork = nil
            if snapshot.state == .idle {
                store.update(state: .done, label: "DONE", app: nil, ttl: StatusBusStore.defaultDoneTTL)
            }
            renderCurrentState()
            onPreviewChange?()
        } else if snapshot.state == .idle && pomodoro.isRunning {
            renderLabel()
        }
    }

    private func activateApplication(bundleIdentifier: String) {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).first {
            running.activate(options: [.activateIgnoringOtherApps])
            return
        }
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            NSLog("BarPilot PilotPet: could not find app for bundle id \(bundleIdentifier)")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
            if let error {
                NSLog("BarPilot PilotPet: failed to open \(bundleIdentifier): \(error)")
            }
        }
    }

    private func updateAnimationTimer() {
        frameTimer?.invalidate()
        frameTimer = nil

        guard shouldAnimate else { return }

        let interval = PilotPetRenderer.frameInterval(for: snapshot.state)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.advanceFrame()
        }
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func advanceFrame() {
        guard shouldAnimate else {
            updateAnimationTimer()
            return
        }

        let count = PilotPetRenderer.frameCount(for: snapshot.state)
        frameIndex = (frameIndex + 1) % max(1, count)
        spriteView.update(state: snapshot.state, frame: frameIndex)

        handlePomodoroTick()
        onPreviewChange?()
    }

    private func renderCurrentState() {
        spriteView.update(state: snapshot.state, frame: frameIndex)
        layer?.borderColor = PilotPetRenderer.accentColor(for: snapshot.state).cgColor
        renderLabel()
    }

    private func renderLabel() {
        if snapshot.state != .idle {
            labelField.stringValue = snapshot.label ?? PilotPetRenderer.defaultLabel(for: snapshot.state)
            labelField.textColor = PilotPetRenderer.textColor(for: snapshot.state)
            return
        }

        if let countdown = pomodoro.formattedCountdown() {
            labelField.stringValue = countdown
            labelField.textColor = pomodoro.isPaused
                ? NSColor(srgbRed: 1.0, green: 0.80, blue: 0.35, alpha: 0.72)
                : NSColor(white: 0.96, alpha: 0.95)
        } else if let label = snapshot.label, !label.isEmpty {
            labelField.stringValue = label
            labelField.textColor = PilotPetRenderer.textColor(for: .idle)
        } else {
            labelField.stringValue = PilotPetRenderer.defaultLabel(for: .idle)
            labelField.textColor = PilotPetRenderer.textColor(for: .idle)
        }
    }

    deinit {
        pomodoroCompletionWork?.cancel()
        pomodoroCompletionWork = nil
        frameTimer?.invalidate()
        frameTimer = nil
        cancellables.removeAll()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            wsCenter.removeObserver(observer)
        }
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }
}

private final class PilotPetSpriteView: NSView {
    private var state: PilotState = .idle
    private var frameIndex = 0

    func update(state: PilotState, frame: Int) {
        self.state = state
        self.frameIndex = frame
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        PilotPetRenderer.draw(state: state, frame: frameIndex, in: context, rect: bounds)
    }
}
