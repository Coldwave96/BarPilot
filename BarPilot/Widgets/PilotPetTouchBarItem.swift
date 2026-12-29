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
        activity = .petted
        remainingTicks = 9 // ~1.5s at 6 FPS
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
        onPetHaptic: @escaping () -> Void = {}
    ) {
        petView = PilotPetView(store: store, species: species, onPetHaptic: onPetHaptic)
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
    private let onPetHaptic: () -> Void
    private let spriteView = PilotPetSpriteView()
    private let labelField = NSTextField(labelWithString: "")
    private let tapButton = NSButton()

    private(set) var species: PetSpecies
    private var snapshot: StatusBusSnapshot = .idle
    private var idleController = PetIdleBehaviorController()
    private var frameIndex = 0
    private var scheduledInterval: TimeInterval = 0
    private var frameTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var speciesObserver: NSObjectProtocol?
    private var occlusionObserver: NSObjectProtocol?

    private var isScreenAwake = true
    private var isSystemAwake = true
    private var isSessionActive = true
    private var isInWindow = false
    private var isWindowVisible = false
    private var currentSpriteX: CGFloat = PetIdleBehaviorController.edgeInset

    var isAnimating: Bool { frameTimer != nil }
    var currentPose: PetVisualPose { isRoamingIdle ? idleController.pose : PetVisualPose.from(state: snapshot.state) }
    var displayedText: String { labelField.isHidden ? "" : labelField.stringValue }
    var shouldAnimate: Bool {
        isInWindow && isWindowVisible && isScreenAwake && isSystemAwake && isSessionActive && !isHiddenOrHasHiddenAncestor
    }

    private var isRoamingIdle: Bool {
        snapshot.state == .idle
    }

    init(
        store: StatusBusStore = .shared,
        species: PetSpecies? = nil,
        onPetHaptic: @escaping () -> Void = {}
    ) {
        self.store = store
        self.species = species ?? PetPreferences.species
        self.onPetHaptic = onPetHaptic
        super.init(frame: NSRect(x: 0, y: 0, width: PilotPetTouchBarItem.defaultWidth, height: 30))
        setupViews()
        observeWorkspace()
        if species == nil {
            observeSpecies()
        }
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
        labelField.font = NSFont.systemFont(ofSize: 11, weight: .medium)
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
            spriteView.leadingAnchor.constraint(equalTo: leadingAnchor),
            spriteView.trailingAnchor.constraint(equalTo: trailingAnchor),
            spriteView.topAnchor.constraint(equalTo: topAnchor),
            spriteView.bottomAnchor.constraint(equalTo: bottomAnchor),
            labelField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: PetIdleBehaviorController.edgeInset + PetIdleBehaviorController.spriteSize + 4),
            labelField.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -6),
            labelField.centerYAnchor.constraint(equalTo: centerYAnchor),
            tapButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            tapButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            tapButton.topAnchor.constraint(equalTo: topAnchor),
            tapButton.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    override func layout() {
        super.layout()
        if isRoamingIdle {
            idleController.clamp(habitatWidth: effectiveHabitatWidth)
            currentSpriteX = idleController.x
            spriteView.update(
                species: species,
                pose: currentPose,
                frame: frameIndex,
                facingLeft: idleController.facingLeft,
                offsetX: currentSpriteX,
                offsetY: idleController.verticalOffset(for: species.locomotion)
            )
        }
    }

    private var effectiveHabitatWidth: CGFloat {
        bounds.width > 0 ? bounds.width : PilotPetTouchBarItem.defaultWidth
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

    private func observeStore() {
        store.publisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] next in
                guard let self else { return }
                let previousRoaming = self.isRoamingIdle
                let stateChanged = next.state != self.snapshot.state
                self.snapshot = next
                if stateChanged || previousRoaming != self.isRoamingIdle {
                    self.frameIndex = 0
                }
                self.renderCurrentState()
                self.updateAnimationTimer()
                self.onPreviewChange?()
            }
            .store(in: &cancellables)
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
            updateAnimationTimer()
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

    func setSystemAwake(_ awake: Bool) {
        isSystemAwake = awake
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
            idleController.triggerPetting()
            frameIndex = 0
            onPetHaptic()
            renderCurrentState()
            updateAnimationTimer()
            onPreviewChange?()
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

        if isRoamingIdle {
            let previousPose = idleController.pose
            idleController.tick(habitatWidth: effectiveHabitatWidth, locomotion: species.locomotion)
            if idleController.pose != previousPose {
                frameIndex = 0
                updateAnimationTimer()
            } else {
                let count = PilotPetRenderer.frameCount(for: species, pose: idleController.pose)
                frameIndex = (frameIndex + 1) % max(1, count)
            }
        } else {
            let pose = PetVisualPose.from(state: snapshot.state)
            let count = PilotPetRenderer.frameCount(for: species, pose: pose)
            frameIndex = (frameIndex + 1) % max(1, count)
        }

        renderCurrentState()
        onPreviewChange?()
    }

    private func renderCurrentState() {
        let pose = currentPose
        let facingLeft = isRoamingIdle ? idleController.facingLeft : false
        if isRoamingIdle {
            idleController.clamp(habitatWidth: effectiveHabitatWidth)
            currentSpriteX = idleController.x
            labelField.isHidden = true
            labelField.stringValue = ""
        } else {
            currentSpriteX = PetIdleBehaviorController.edgeInset
            labelField.isHidden = false
            labelField.stringValue = snapshot.label ?? PilotPetRenderer.defaultLabel(for: snapshot.state)
            labelField.textColor = PilotPetRenderer.textColor(for: snapshot.state)
        }

        let offsetY = isRoamingIdle ? idleController.verticalOffset(for: species.locomotion) : 0
        spriteView.update(
            species: species,
            pose: pose,
            frame: frameIndex,
            facingLeft: facingLeft,
            offsetX: currentSpriteX,
            offsetY: offsetY
        )
        layer?.borderColor = PilotPetRenderer.accentColor(for: snapshot.state).cgColor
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
    private var hasRendered = false
    private var species: PetSpecies = .aviatorCat
    private var pose: PetVisualPose = .idleStand
    private var frameIndex = 0
    private var facingLeft = false
    private var offsetX: CGFloat = PetIdleBehaviorController.edgeInset
    private var offsetY: CGFloat = 0

    func update(species: PetSpecies, pose: PetVisualPose, frame: Int, facingLeft: Bool, offsetX: CGFloat, offsetY: CGFloat) {
        if hasRendered
            && self.species == species
            && self.pose == pose
            && self.frameIndex == frame
            && self.facingLeft == facingLeft
            && self.offsetX == offsetX
            && self.offsetY == offsetY {
            return
        }
        hasRendered = true
        self.species = species
        self.pose = pose
        self.frameIndex = frame
        self.facingLeft = facingLeft
        self.offsetX = offsetX
        self.offsetY = offsetY
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let size = PetIdleBehaviorController.spriteSize
        let centeredY = floor((bounds.height - size) * 0.5)
        let maxY = max(0, bounds.height - size)
        let y = min(max(0, centeredY + round(offsetY)), maxY)
        let spriteRect = CGRect(x: round(offsetX), y: y, width: size, height: size)
        PilotPetRenderer.draw(
            species: species,
            pose: pose,
            frame: frameIndex,
            facingLeft: facingLeft,
            in: context,
            rect: spriteRect
        )
    }
}
