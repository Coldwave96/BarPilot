import AppKit
import AudioToolbox
import Combine
import CoreAudio

/// Thread-safe, value-based CoreAudio output helpers shared by `VolumeViewController` and `MuteBarItem`.
enum CoreAudioOutput {
    static let muteVolumeThreshold: Float32 = 0.005
    static let unmuteFallbackVolume: Float32 = 0.25

    enum MuteToggleAction: Equatable {
        case mute
        case unmute(restoreVolume: Float32?)
    }

    static let routeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    static let volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    static let muteAddress = AudioObjectPropertyAddress(
        mSelector: kAudioDevicePropertyMute,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    private static func readUInt32(object: AudioObjectID, address: AudioObjectPropertyAddress) -> UInt32? {
        guard object != AudioObjectID(kAudioObjectUnknown) else { return nil }
        var property = address
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(object, &property, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    static var defaultDeviceID: AudioObjectID {
        readUInt32(object: AudioObjectID(kAudioObjectSystemObject), address: routeAddress) ?? AudioObjectID(kAudioObjectUnknown)
    }

    private static var defaultTransportType: UInt32? {
        let address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return readUInt32(object: defaultDeviceID, address: address)
    }

    static func isBluetoothTransport(_ transportType: UInt32?) -> Bool {
        transportType == UInt32(kAudioDeviceTransportTypeBluetooth) || transportType == UInt32(kAudioDeviceTransportTypeBluetoothLE)
    }

    static func bluetoothOutputPublisher() -> AnyPublisher<Bool, Never> {
        Deferred {
            let systemObject = AudioObjectID(kAudioObjectSystemObject)
            let output = CurrentValueSubject<Bool, Never>(false)
            let refresh = { output.send(isBluetoothTransport(defaultTransportType)) }
            let listener: AudioObjectPropertyListenerBlock = { _, _ in refresh() }
            addListener(object: systemObject, address: routeAddress, block: listener)
            refresh()
            return output.removeDuplicates().handleEvents(receiveCancel: {
                removeListener(object: systemObject, address: routeAddress, block: listener)
            })
        }.eraseToAnyPublisher()
    }

    static func outputVolume(device: AudioObjectID = defaultDeviceID) -> Float32 {
        guard device != AudioObjectID(kAudioObjectUnknown) else { return 0.5 }
        var volume: Float32 = 0.5
        var size = UInt32(MemoryLayout.size(ofValue: volume))
        var address = volumeAddress
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &volume)
        return volume
    }

    @discardableResult
    static func setOutputVolume(_ volume: Float32, device: AudioObjectID = defaultDeviceID, syncMute: Bool = true) -> OSStatus {
        guard device != AudioObjectID(kAudioObjectUnknown) else { return kAudioHardwareBadObjectError }
        var outputVolume = min(max(volume, 0), 1)
        if syncMute {
            let shouldMute = outputVolume <= muteVolumeThreshold
            if let muted = isMuted(device: device), muted != shouldMute {
                _ = setMute(shouldMute, device: device)
            }
        }
        let size = UInt32(MemoryLayout.size(ofValue: outputVolume))
        var address = volumeAddress
        return AudioObjectSetPropertyData(device, &address, 0, nil, size, &outputVolume)
    }

    static func isMuted(device: AudioObjectID = defaultDeviceID) -> Bool? {
        readUInt32(object: device, address: muteAddress).map { $0 != 0 }
    }

    static func canSetMute(device: AudioObjectID) -> Bool {
        guard device != AudioObjectID(kAudioObjectUnknown) else { return false }
        var address = muteAddress
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(device, &address, &settable) == noErr else { return false }
        return settable.boolValue
    }

    @discardableResult
    static func setMute(_ muted: Bool, device: AudioObjectID = defaultDeviceID) -> OSStatus {
        guard device != AudioObjectID(kAudioObjectUnknown) else { return kAudioHardwareBadObjectError }
        var muteVal: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout.size(ofValue: muteVal))
        var address = muteAddress
        return AudioObjectSetPropertyData(device, &address, 0, nil, size, &muteVal)
    }

    static func nextMuteToggleAction(isMuted: Bool, volume: Float32) -> MuteToggleAction {
        if isMuted || volume <= muteVolumeThreshold {
            return .unmute(restoreVolume: volume <= muteVolumeThreshold ? unmuteFallbackVolume : nil)
        }
        return .mute
    }

    static func addListener(
        object: AudioObjectID,
        address: AudioObjectPropertyAddress,
        block: @escaping AudioObjectPropertyListenerBlock
    ) {
        guard object != AudioObjectID(kAudioObjectUnknown) else { return }
        var copy = address
        AudioObjectAddPropertyListenerBlock(object, &copy, DispatchQueue.main, block)
    }

    static func removeListener(
        object: AudioObjectID,
        address: AudioObjectPropertyAddress,
        block: @escaping AudioObjectPropertyListenerBlock
    ) {
        guard object != AudioObjectID(kAudioObjectUnknown) else { return }
        var copy = address
        AudioObjectRemovePropertyListenerBlock(object, &copy, DispatchQueue.main, block)
    }
}

class VolumeViewController: SliderTouchBarItem {
    private var currentDeviceId = AudioObjectID(kAudioObjectUnknown)

    // CoreAudio removes a listener only when it gets the same block object back, so each listener is
    // stored once instead of passing a method reference (a new block per call).
    private var routeListener: AudioObjectPropertyListenerBlock?
    private var volumeListener: AudioObjectPropertyListenerBlock?
    private var muteListener: AudioObjectPropertyListenerBlock?

    /// Setting the volume and mute flag blocks CoreAudio for ~15–50 ms, so writes run on a serial
    /// background queue and coalesce rapid slider drags.
    private let applyQueue = DispatchQueue(label: "com.coldwave96.BarPilot.volume")
    private var pendingVolume: Float32? // main thread
    private var isApplying = false // main thread

    init(identifier: NSTouchBarItem.Identifier, image: NSImage? = nil) {
        super.init(identifier: identifier, image: image, usesDynamicKnob: image == nil)

        currentDeviceId = CoreAudioOutput.defaultDeviceID
        let initialVolume = CoreAudioOutput.outputVolume(device: currentDeviceId)
        sliderItem.floatValue = initialVolume * 100
        let initiallyMuted = CoreAudioOutput.isMuted(device: currentDeviceId) ?? (initialVolume <= CoreAudioOutput.muteVolumeThreshold)
        updateKnobIcon(level: initialVolume, muted: initiallyMuted)

        routeListener = { [weak self] _, _ in self?.audioRouteChanged() }
        volumeListener = { [weak self] _, _ in self?.showCurrentVolume() }
        muteListener = { [weak self] _, _ in self?.showCurrentVolume() }

        if let routeListener {
            CoreAudioOutput.addListener(
                object: AudioObjectID(bitPattern: kAudioObjectSystemObject),
                address: CoreAudioOutput.routeAddress,
                block: routeListener
            )
        }
        addCurrentAudioListeners()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        removeCurrentAudioListeners()
        if let routeListener {
            CoreAudioOutput.removeListener(
                object: AudioObjectID(bitPattern: kAudioObjectSystemObject),
                address: CoreAudioOutput.routeAddress,
                block: routeListener
            )
        }
    }

    override func userDidChangeLevel(_ normalized: Float) {
        updateKnobIcon(level: normalized, muted: normalized <= CoreAudioOutput.muteVolumeThreshold)
        pendingVolume = normalized
        applyPendingVolume()
    }

    private func updateKnobIcon(level: Float, muted: Bool) {
        updateDynamicKnob(symbolName: DynamicSliderIcon.volumeSymbolName(level: level, muted: muted))
    }

    private func audioRouteChanged() {
        removeCurrentAudioListeners()
        currentDeviceId = CoreAudioOutput.defaultDeviceID
        addCurrentAudioListeners()
        showCurrentVolume()
    }

    private func addCurrentAudioListeners() {
        if let volumeListener {
            CoreAudioOutput.addListener(object: currentDeviceId, address: CoreAudioOutput.volumeAddress, block: volumeListener)
        }
        if let muteListener {
            CoreAudioOutput.addListener(object: currentDeviceId, address: CoreAudioOutput.muteAddress, block: muteListener)
        }
    }

    private func removeCurrentAudioListeners() {
        if let volumeListener {
            CoreAudioOutput.removeListener(object: currentDeviceId, address: CoreAudioOutput.volumeAddress, block: volumeListener)
        }
        if let muteListener {
            CoreAudioOutput.removeListener(object: currentDeviceId, address: CoreAudioOutput.muteAddress, block: muteListener)
        }
    }

    private func showCurrentVolume() {
        let level = CoreAudioOutput.outputVolume(device: currentDeviceId)
        let muted = CoreAudioOutput.isMuted(device: currentDeviceId) ?? (level <= CoreAudioOutput.muteVolumeThreshold)
        updateDisplayedLevel(level)
        if !sliderItem.isHoldingUserChange {
            updateKnobIcon(level: level, muted: muted)
        }
    }

    private func applyPendingVolume() {
        guard !isApplying, let volume = pendingVolume else { return }
        pendingVolume = nil
        isApplying = true
        let device = currentDeviceId
        applyQueue.async {
            // Avoid upgrading `weak self` on the background queue so AppKit views are never deallocated off-main.
            CoreAudioOutput.setOutputVolume(volume, device: device, syncMute: true)
            DispatchQueue.main.async { [weak self] in
                self?.isApplying = false
                self?.applyPendingVolume()
            }
        }
    }
}
