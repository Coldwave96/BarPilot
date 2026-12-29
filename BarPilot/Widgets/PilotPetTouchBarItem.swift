//
//  PilotPetTouchBarItem.swift
//  BarPilot
//
//  Touch Bar electronic pet habitat: multi-species pixel pets with lively roaming idle
//  behaviors, tap-to-pet heart reactions, StatusBus integration, and strict 0 FPS sleep.
//

import AppKit
import Combine

/// Pure deterministic controller for idle Touch Bar habitat roaming, blinking, dozing, hopping, and petting.
struct PetIdleBehaviorController: Equatable {
    enum Activity: Equatable {
        case stand
        case blink
        case walkLeft
        case walkRight
        case hop
        case doze
        case petted
    }

    static let spriteSize: CGFloat = 24
    static let edgeInset: CGFloat = 4
    static let walkStep: CGFloat = 2.5

    private(set) var x: CGFloat = edgeInset
    private(set) var facingLeft = false
    private(set) var activity: Activity = .stand
    private(set) var remainingTicks: Int = 2
    private(set) var motionPhase: Int = 0
    private var destination: CGFloat?

    var pose: PetVisualPose {
        switch activity {
        case .stand: return .idleStand
        case .blink: return .blink
        case .walkLeft, .walkRight: return .walk
        case .hop: return .hop
        case .doze: return .doze
        case .petted: return .petted
        }
    }

    func verticalOffset(for locomotion: PetLocomotion) -> CGFloat {
        switch locomotion {
        case .ground:
            return 0
        case .swim:
            return round(sin(Double(motionPhase) * 0.55) * 1.5)
        case .fly:
            return round(sin(Double(motionPhase) * 0.45) * 2.0) + 1.0
        }
    }

    mutating func triggerPetting() {
        destination = nil
        activity = .petted
        remainingTicks = 9 // ~1.5s at 6 FPS
    }

    mutating func move(toward pointX: CGFloat) {
        destination = pointX - Self.spriteSize / 2
        facingLeft = pointX < x + Self.spriteSize / 2
        activity = facingLeft ? .walkLeft : .walkRight
    }

    mutating func clamp(habitatWidth: CGFloat) {
        let maxX = max(Self.edgeInset, habitatWidth - Self.spriteSize - Self.edgeInset)
        x = min(max(Self.edgeInset, x), maxX)
    }

    mutating func tick(
        habitatWidth: CGFloat,
        locomotion: PetLocomotion = .ground,
        randomUnit: () -> Double = { Double.random(in: 0 ..< 1) }
    ) {
        motionPhase &+= 1
        let minX = Self.edgeInset
        let maxX = max(minX, habitatWidth - Self.spriteSize - Self.edgeInset)
        let canRoam = (maxX - minX) >= 12

        if let destination {
            let target = min(max(minX, destination), maxX)
            let distance = target - x
            if abs(distance) <= Self.walkStep {
                x = target
                self.destination = nil
                activity = .stand
                remainingTicks = 6
            } else {
                facingLeft = distance < 0
                activity = facingLeft ? .walkLeft : .walkRight
                x += facingLeft ? -Self.walkStep : Self.walkStep
            }
            return
        }

        switch activity {
        case .walkLeft:
            facingLeft = true
            x -= Self.walkStep
            if x <= minX {
                x = minX
                facingLeft = false
                activity = canRoam ? .walkRight : .stand
            }
        case .walkRight:
            facingLeft = false
            x += Self.walkStep
            if x >= maxX {
                x = maxX
                facingLeft = true
                activity = canRoam ? .walkLeft : .stand
            }
        default:
            x = min(max(minX, x), maxX)
        }

        remainingTicks -= 1
        guard remainingTicks <= 0 else { return }

        if activity == .petted {
            activity = .stand
            remainingTicks = 2
            return
        }

        chooseNextActivity(canRoam: canRoam, minX: minX, maxX: maxX, locomotion: locomotion, roll: randomUnit())
    }

    private mutating func chooseNextActivity(
        canRoam: Bool,
        minX: CGFloat,
        maxX: CGFloat,
        locomotion: PetLocomotion,
        roll: Double
    ) {
        let r = min(max(roll, 0), 0.9999)
        if canRoam {
            if locomotion == .swim || locomotion == .fly {
                switch r {
                case 0.0 ..< 0.40:
                    if x <= minX + 4 {
                        activity = .walkRight
                        facingLeft = false
                    } else {
                        activity = .walkLeft
                        facingLeft = true
                    }
                    remainingTicks = 18
                case 0.40 ..< 0.80:
                    if x >= maxX - 4 {
                        activity = .walkLeft
                        facingLeft = true
                    } else {
                        activity = .walkRight
                        facingLeft = false
                    }
                    remainingTicks = 18
                case 0.80 ..< 0.90:
                    activity = .hop
                    remainingTicks = 6
                case 0.90 ..< 0.96:
                    activity = .blink
                    remainingTicks = 4
                default:
                    activity = .doze
                    remainingTicks = 6
                }
                return
            }

            switch r {
            case 0.0 ..< 0.28:
                if x <= minX + 4 {
                    activity = .walkRight
                    facingLeft = false
                } else {
                    activity = .walkLeft
                    facingLeft = true
                }
                remainingTicks = 14
            case 0.28 ..< 0.56:
                if x >= maxX - 4 {
                    activity = .walkLeft
                    facingLeft = true
                } else {
                    activity = .walkRight
                    facingLeft = false
                }
                remainingTicks = 14
            case 0.56 ..< 0.72:
                activity = .blink
                remainingTicks = 4
            case 0.72 ..< 0.86:
                activity = .hop
                remainingTicks = 6
            case 0.86 ..< 0.96:
                activity = .doze
                remainingTicks = 8
            default:
                activity = .stand
                remainingTicks = 3
            }
        } else {
            switch r {
            case 0.0 ..< 0.35:
                activity = .blink
                remainingTicks = 4
            case 0.35 ..< 0.65:
                activity = .hop
                remainingTicks = 6
            case 0.65 ..< 0.88:
                activity = .doze
                remainingTicks = 8
            default:
                activity = .stand
                remainingTicks = 3
            }
        }
    }
}

final class PilotPetTouchBarItem: NSCustomTouchBarItem, TouchBarPreviewSource {
    static let defaultWidth: CGFloat = 120
    let previewChanges = PreviewChanges()

    let petView: PilotPetView

    init(
        identifier: NSTouchBarItem.Identifier,
        store: StatusBusStore = .shared,
        species: PetSpecies? = nil,
        bluetoothOutputPublisher: AnyPublisher<Bool, Never>? = nil,
        onPetHaptic: @escaping () -> Void = {}
    ) {
        petView = PilotPetView(store: store, species: species, bluetoothOutputPublisher: bluetoothOutputPublisher, onPetHaptic: onPetHaptic)
        super.init(identifier: identifier)
        petView.onPreviewChange = { [weak self] in
            self?.previewChanges.send()
        }
        view = petView
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func previewTap(at point: NSPoint) {
        petView.handleTap(atX: point.x)
    }
}

final class PilotPetView: NSView {
    var onPreviewChange: (() -> Void)?

    private static let bluetoothIndicatorSize: CGFloat = 12
    private static let bluetoothIndicatorInset: CGFloat = 5
    private let collection: PetCollection?
    private let bluetoothOutputPublisher: AnyPublisher<Bool, Never>?
    private let onPetHaptic: () -> Void
    private let spriteView = PilotPetSpriteView()
    private let labelField = NSTextField(labelWithString: "")
    private let taskCountField = NSTextField(labelWithString: "")
    private let bluetoothOutputIndicator = NSImageView()
    private let tapButton = NSButton()
    private let taskPan = NSPanGestureRecognizer()
    private lazy var labelTrailingToCount = labelField.trailingAnchor.constraint(lessThanOrEqualTo: taskCountField.leadingAnchor, constant: -2)

    private(set) var species: PetSpecies
    private var snapshot: StatusBusSnapshot = .idle
    private var switchableTasks: [StatusBusSnapshot] = []
    private var selectedTaskSource: String?
    private var celebrationEndsAt: TimeInterval = 0
    private var idleController = PetIdleBehaviorController()
    private var frameIndex = 0
    private var scheduledInterval: TimeInterval = 0
    private var frameTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var bluetoothOutputObservation: AnyCancellable?
    private var isBluetoothOutputActive = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var speciesObserver: NSObjectProtocol?
    private var occlusionObserver: NSObjectProtocol?

    private var isScreenAwake = true
    private var isSystemAwake = true
    private var isSessionActive = true
    private var isInWindow = false
    private var isWindowVisible = false

    var isAnimating: Bool { frameTimer != nil }
    var currentPose: PetVisualPose { isRoamingIdle ? idleController.pose : PetVisualPose.from(state: snapshot.state) }
    var displayedText: String { labelField.isHidden ? "" : labelField.stringValue }
    var isBluetoothOutputIndicatorVisible: Bool { !bluetoothOutputIndicator.isHidden }
    var taskCount: Int { switchableTasks.count }
    var isCelebrating: Bool { ProcessInfo.processInfo.systemUptime < celebrationEndsAt }
    var shouldAnimate: Bool {
        isInWindow && isWindowVisible && isScreenAwake && isSystemAwake && isSessionActive && !isHiddenOrHasHiddenAncestor
    }

    private var isRoamingIdle: Bool {
        snapshot.state == .idle
    }

    init(
        store: StatusBusStore = .shared,
        species: PetSpecies? = nil,
        collection: PetCollection? = nil,
        bluetoothOutputPublisher: AnyPublisher<Bool, Never>? = nil,
        onPetHaptic: @escaping () -> Void = {}
    ) {
        self.collection = collection ?? (store === StatusBusStore.shared ? PetCollection.shared : nil)
        self.bluetoothOutputPublisher = bluetoothOutputPublisher
        self.species = species ?? PetPreferences.species
        self.onPetHaptic = onPetHaptic
        super.init(frame: NSRect(x: 0, y: 0, width: PilotPetTouchBarItem.defaultWidth, height: 30))
        setupViews()
        observeWorkspace()
        if species == nil {
            observeSpecies()
        }
        store.tasksPublisher
            .sink { [weak self] in self?.updateTasks($0) }
            .store(in: &cancellables)
        store.taskSuccessPublisher
            .sink { [weak self] in self?.celebrationEndsAt = ProcessInfo.processInfo.systemUptime + 1.5 }
            .store(in: &cancellables)
        if bluetoothOutputPublisher != nil {
            NotificationCenter.default.publisher(for: PetPreferences.bluetoothOutputDidChange)
                .sink { [weak self] _ in self?.updateBluetoothOutputMonitoring() }
                .store(in: &cancellables)
        }
        self.collection?.$wornAccessory.sink { [weak self] accessory in
            self?.spriteView.accessory = accessory
            self?.onPreviewChange?()
        }.store(in: &cancellables)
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
        labelField.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        labelField.alignment = .left
        labelField.lineBreakMode = .byTruncatingTail
        labelField.maximumNumberOfLines = 1
        labelField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        taskCountField.translatesAutoresizingMaskIntoConstraints = false
        taskCountField.font = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .semibold)
        taskCountField.alignment = .right
        taskCountField.textColor = .secondaryLabelColor

        bluetoothOutputIndicator.translatesAutoresizingMaskIntoConstraints = false
        bluetoothOutputIndicator.image = NSImage(systemSymbolName: "headphones", accessibilityDescription: L10n.tr("Bluetooth Audio Output"))
        bluetoothOutputIndicator.contentTintColor = .white
        bluetoothOutputIndicator.isHidden = true

        tapButton.translatesAutoresizingMaskIntoConstraints = false
        tapButton.title = ""
        tapButton.isBordered = false
        tapButton.setButtonType(.momentaryChange)
        tapButton.focusRingType = .none
        tapButton.target = self
        tapButton.action = #selector(handleButtonTap)

        addSubview(spriteView)
        addSubview(labelField)
        addSubview(taskCountField)
        addSubview(bluetoothOutputIndicator)
        addSubview(tapButton)

        taskPan.target = self
        taskPan.action = #selector(handleTaskPan(_:))
        taskPan.numberOfTouchesRequired = 1
        taskPan.allowedTouchTypes = .direct
        taskPan.delaysPrimaryMouseButtonEvents = true
        addGestureRecognizer(taskPan)

        let defaultWidth = widthAnchor.constraint(equalToConstant: PilotPetTouchBarItem.defaultWidth)
        defaultWidth.priority = .defaultHigh

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 30),
            defaultWidth,
            spriteView.leadingAnchor.constraint(equalTo: leadingAnchor),
            spriteView.trailingAnchor.constraint(equalTo: trailingAnchor),
            spriteView.topAnchor.constraint(equalTo: topAnchor),
            spriteView.bottomAnchor.constraint(equalTo: bottomAnchor),
            labelField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PetIdleBehaviorController.edgeInset + PetIdleBehaviorController.spriteSize + 4),
            labelField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            labelField.centerYAnchor.constraint(equalTo: centerYAnchor),
            taskCountField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -5),
            taskCountField.centerYAnchor.constraint(equalTo: centerYAnchor),
            taskCountField.widthAnchor.constraint(equalToConstant: 17),
            bluetoothOutputIndicator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.bluetoothIndicatorInset),
            bluetoothOutputIndicator.centerYAnchor.constraint(equalTo: centerYAnchor),
            bluetoothOutputIndicator.widthAnchor.constraint(equalToConstant: Self.bluetoothIndicatorSize),
            bluetoothOutputIndicator.heightAnchor.constraint(equalToConstant: Self.bluetoothIndicatorSize),
            tapButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            tapButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            tapButton.topAnchor.constraint(equalTo: topAnchor),
            tapButton.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    override func layout() {
        super.layout()
        if isRoamingIdle {
            updateSprite()
        }
    }

    private var effectiveHabitatWidth: CGFloat {
        bounds.width > 0 ? bounds.width : PilotPetTouchBarItem.defaultWidth
    }

    private var showsBluetoothOutputIndicator: Bool {
        let minWidth = PetIdleBehaviorController.spriteSize + PetIdleBehaviorController.edgeInset * 2
            + Self.bluetoothIndicatorSize + Self.bluetoothIndicatorInset
        return isRoamingIdle && isBluetoothOutputActive && effectiveHabitatWidth >= minWidth
    }

    private var roamingHabitatWidth: CGFloat {
        effectiveHabitatWidth - (showsBluetoothOutputIndicator ? Self.bluetoothIndicatorSize + Self.bluetoothIndicatorInset : 0)
    }

    /// Private AppKit windows hosting Touch Bar content (NSFunctionRow / DFR) are not backed
    /// by an NSScreen and never report `NSWindow.OcclusionState.visible`.
    private static func isTouchBarHostWindow(_ window: NSWindow) -> Bool {
        let className = NSStringFromClass(type(of: window))
        if className.contains("FunctionRow") || className.contains("TouchBar") || className.contains("DFR") {
            return true
        }
        return window.screen == nil
    }

    private func updateTasks(_ tasks: [StatusBusSnapshot]) {
        switchableTasks = tasks.filter { $0.state != .done }
        let showsCount = taskCount > 1
        taskCountField.isHidden = !showsCount
        taskCountField.stringValue = showsCount ? String(taskCount) : ""
        labelTrailingToCount.isActive = showsCount
        if taskPan.isEnabled != showsCount {
            taskPan.isEnabled = showsCount
        }

        let selected = selectedTaskSource.flatMap { source in switchableTasks.first { $0.source == source } }
        selectedTaskSource = selected?.source
        showTask(selected ?? tasks.first ?? .idle)
    }

    private func showTask(_ next: StatusBusSnapshot) {
        if next.state != snapshot.state || next.source != snapshot.source {
            frameIndex = 0
        }
        snapshot = next
        labelField.isHidden = isRoamingIdle
        labelField.stringValue = isRoamingIdle ? "" : (snapshot.label ?? PilotPetRenderer.defaultLabel(for: snapshot.state))
        labelField.textColor = PilotPetRenderer.textColor(for: snapshot.state)
        renderCurrentState()
        updateAnimationTimer()
        onPreviewChange?()
    }

    @objc private func handleTaskPan(_ sender: NSPanGestureRecognizer) {
        guard sender.state == .ended else { return }
        let distance = sender.translation(in: self)
        guard abs(distance.x) >= 12, abs(distance.x) > abs(distance.y) else { return }
        cycleTask(forward: distance.x < 0)
    }

    func cycleTask(forward: Bool) {
        guard taskCount > 1, let index = switchableTasks.firstIndex(where: { $0.source == snapshot.source }) else { return }
        let next = switchableTasks[(index + (forward ? 1 : taskCount - 1)) % taskCount]
        selectedTaskSource = next.source
        showTask(next)
    }

    private func observeSpecies() {
        speciesObserver = NotificationCenter.default.addObserver(
            forName: PetPreferences.speciesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self else { return }
            self.species = (notification.object as? PetSpecies) ?? PetPreferences.species
            self.frameIndex = 0
            self.renderCurrentState()
            self.updateAnimationTimer()
            self.onPreviewChange?()
        }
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
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                self?.setSystemAwake(false)
            }
        )
        workspaceObservers.append(
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                self?.setSystemAwake(true)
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
            updateVisibility()
            return
        }

        isInWindow = true
        if Self.isTouchBarHostWindow(window) {
            isWindowVisible = true
        } else {
            isWindowVisible = window.occlusionState.contains(.visible)
            occlusionObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                guard let self, let window else { return }
                self.setWindowOcclusionVisible(window.occlusionState.contains(.visible))
            }
        }
        updateVisibility()
    }

    override func viewDidHide() {
        super.viewDidHide()
        updateVisibility()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        updateVisibility()
    }

    // Internal hooks for deterministic 0 FPS unit tests.
    func setScreenAwake(_ awake: Bool) {
        isScreenAwake = awake
        updateVisibility()
    }

    func setSystemAwake(_ awake: Bool) {
        isSystemAwake = awake
        updateVisibility()
    }

    func setSessionActive(_ active: Bool) {
        isSessionActive = active
        updateVisibility()
    }

    func setWindowOcclusionVisible(_ visible: Bool) {
        isWindowVisible = visible
        updateVisibility()
    }

    func attachForTesting(inWindow: Bool, visible: Bool) {
        isInWindow = inWindow
        isWindowVisible = visible
        updateVisibility()
    }

    private func updateVisibility() {
        updateAnimationTimer()
        updateBluetoothOutputMonitoring()
    }

    private func updateBluetoothOutputMonitoring() {
        guard let bluetoothOutputPublisher, PetPreferences.showsBluetoothOutput, shouldAnimate else {
            bluetoothOutputObservation = nil
            setBluetoothOutputActive(false)
            return
        }
        guard bluetoothOutputObservation == nil else { return }
        bluetoothOutputObservation = bluetoothOutputPublisher.sink { [weak self] active in
            self?.setBluetoothOutputActive(active)
        }
    }

    private func setBluetoothOutputActive(_ active: Bool) {
        guard isBluetoothOutputActive != active else { return }
        isBluetoothOutputActive = active
        updateSprite()
    }

    @objc private func handleButtonTap() {
        if let event = NSApp.currentEvent {
            switch event.type {
            case .directTouch:
                let touch = event.touches(matching: .ended, in: tapButton).first { $0.type == .direct }
                handleTap(atX: touch?.location(in: self).x)
                return
            case .leftMouseDown, .leftMouseUp:
                if let window, event.window === window {
                    handleTap(atX: convert(event.locationInWindow, from: nil).x)
                    return
                }
            default:
                break
            }
        }
        handleTap()
    }

    func handleTap(atX pointX: CGFloat? = nil) {
        guard isRoamingIdle else {
            if let appId = snapshot.app { activateApplication(bundleIdentifier: appId) }
            return
        }

        let spriteRange = idleController.x ... (idleController.x + PetIdleBehaviorController.spriteSize)
        if let pointX, !spriteRange.contains(pointX) {
            idleController.move(toward: pointX)
        } else {
            idleController.triggerPetting()
            collection?.unlock(.heartPin)
            onPetHaptic()
        }
        frameIndex = 0
        renderCurrentState()
        updateAnimationTimer()
        onPreviewChange?()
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
        guard shouldAnimate else {
            frameTimer?.invalidate()
            frameTimer = nil
            scheduledInterval = 0
            return
        }

        let targetInterval = PilotPetRenderer.frameInterval(for: currentPose, species: species)
        if frameTimer != nil && abs(targetInterval - scheduledInterval) < 0.001 {
            return
        }

        frameTimer?.invalidate()
        frameTimer = nil
        scheduledInterval = targetInterval

        let timer = Timer(timeInterval: targetInterval, repeats: true) { [weak self] _ in
            self?.advanceFrame()
        }
        timer.tolerance = targetInterval * 0.15
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    private func advanceFrame() {
        guard shouldAnimate else {
            updateAnimationTimer()
            return
        }

        let previousPose = currentPose
        if isRoamingIdle {
            idleController.tick(habitatWidth: roamingHabitatWidth, locomotion: species.locomotion)
        }
        if currentPose != previousPose {
            frameIndex = 0
            updateAnimationTimer()
        } else {
            frameIndex = (frameIndex + 1) % PilotPetRenderer.frameCount(for: species, pose: currentPose)
        }

        renderCurrentState()
        onPreviewChange?()
    }

    private func renderCurrentState() {
        updateSprite()
        let accentState = isCelebrating && frameIndex.isMultiple(of: 2) ? .done : snapshot.state
        layer?.borderColor = PilotPetRenderer.accentColor(for: accentState).cgColor
    }

    private func updateSprite() {
        let roaming = isRoamingIdle
        bluetoothOutputIndicator.isHidden = !showsBluetoothOutputIndicator
        if roaming {
            idleController.clamp(habitatWidth: roamingHabitatWidth)
        }
        spriteView.content = PilotPetSpriteView.Content(
            species: species,
            pose: currentPose,
            frame: frameIndex,
            facingLeft: roaming && idleController.facingLeft,
            offsetX: roaming ? idleController.x : PetIdleBehaviorController.edgeInset,
            offsetY: roaming ? idleController.verticalOffset(for: species.locomotion) : 0,
            habitat: roaming ? WeatherSkyCache.shared.sky() : nil,
            habitatPhase: roaming ? idleController.motionPhase : 0
        )
    }

    deinit {
        frameTimer?.invalidate()
        frameTimer = nil
        cancellables.removeAll()
        let wsCenter = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers {
            wsCenter.removeObserver(observer)
        }
        if let speciesObserver {
            NotificationCenter.default.removeObserver(speciesObserver)
        }
        if let occlusionObserver {
            NotificationCenter.default.removeObserver(occlusionObserver)
        }
    }
}

private final class PilotPetSpriteView: NSView {
    struct Content: Equatable {
        let species: PetSpecies
        let pose: PetVisualPose
        let frame: Int
        let facingLeft: Bool
        let offsetX: CGFloat
        let offsetY: CGFloat
        let habitat: WeatherSky?
        let habitatPhase: Int
    }

    var content: Content? {
        didSet { if content != oldValue { needsDisplay = true } }
    }

    var accessory: PetAccessory = .none {
        didSet { if accessory != oldValue { needsDisplay = true } }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let content, let context = NSGraphicsContext.current?.cgContext else { return }
        content.habitat?.draw(in: context, bounds: bounds, species: content.species, phase: content.habitatPhase)
        let size = PetIdleBehaviorController.spriteSize
        let centeredY = floor((bounds.height - size) * 0.5)
        let maxY = max(0, bounds.height - size)
        let originY = min(max(0, centeredY + round(content.offsetY)), maxY)
        let spriteRect = CGRect(x: round(content.offsetX), y: originY, width: size, height: size)
        PilotPetRenderer.draw(
            species: content.species,
            pose: content.pose,
            frame: content.frame,
            facingLeft: content.facingLeft,
            in: context,
            rect: spriteRect
        )
        accessory.draw(in: context, beside: spriteRect, facingLeft: content.facingLeft)
    }
}
