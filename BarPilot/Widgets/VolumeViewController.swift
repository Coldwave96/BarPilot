import AppKit
import AudioToolbox
import CoreAudio

class VolumeViewController: SliderTouchBarItem {
    private var currentDeviceId: AudioObjectID = AudioObjectID(0)

    // CoreAudio removes a listener only when it gets the same block object back, so each listener is
    // stored once instead of passing a method reference (a new block per call).
    private var routeListener: AudioObjectPropertyListenerBlock?
    private var volumeListener: AudioObjectPropertyListenerBlock?

    /// Setting the volume and mute flag blocks CoreAudio for ~15–50 ms, so writes run on a serial
    /// background queue and coalesce rapid slider drags.
    private let applyQueue = DispatchQueue(label: "com.coldwave96.BarPilot.volume")
    private var pendingVolume: Float32? // main thread
    private var isApplying = false // main thread

    private var routeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )

    private var volumeAddress = AudioObjectPropertyAddress(
        mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        mScope: kAudioDevicePropertyScopeOutput,
        mElement: kAudioObjectPropertyElementMain
    )

    override init(identifier: NSTouchBarItem.Identifier, image: NSImage? = nil) {
        super.init(identifier: identifier, image: image)
        sliderItem.floatValue = getOutputVolume() * 100

        routeListener = { [weak self] _, _ in DispatchQueue.main.async { self?.audioRouteChanged() } }
        volumeListener = { [weak self] _, _ in DispatchQueue.main.async { self?.showCurrentVolume() } }

        currentDeviceId = defaultDeviceID
        addAudioRouteChangedListener()
        addCurrentAudioVolumeChangedListener()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        removeLastAudioVolumeChangeListener()
        if let listener = routeListener {
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(bitPattern: kAudioObjectSystemObject), &routeAddress, nil, listener)
        }
    }

    override func userDidChangeLevel(_ normalized: Float) {
        pendingVolume = normalized
        applyPendingVolume()
    }

    private func addAudioRouteChangedListener() {
        guard let listener = routeListener else { return }
        AudioObjectAddPropertyListenerBlock(AudioObjectID(bitPattern: kAudioObjectSystemObject), &routeAddress, nil, listener)
    }

    private func audioRouteChanged() {
        removeLastAudioVolumeChangeListener()
        currentDeviceId = defaultDeviceID
        addCurrentAudioVolumeChangedListener()
        showCurrentVolume()
    }

    private func addCurrentAudioVolumeChangedListener() {
        guard let listener = volumeListener else { return }
        AudioObjectAddPropertyListenerBlock(currentDeviceId, &volumeAddress, nil, listener)
    }

    private func removeLastAudioVolumeChangeListener() {
        guard let listener = volumeListener else { return }
        AudioObjectRemovePropertyListenerBlock(currentDeviceId, &volumeAddress, nil, listener)
    }

    private func showCurrentVolume() {
        updateDisplayedLevel(getOutputVolume())
    }

    private func applyPendingVolume() {
        guard !isApplying, let volume = pendingVolume else { return }
        pendingVolume = nil
        isApplying = true
        applyQueue.async { [weak self] in
            _ = self?.setOutputVolume(volume)
            DispatchQueue.main.async {
                self?.isApplying = false
                self?.applyPendingVolume()
            }
        }
    }

    private var defaultDeviceID: AudioObjectID {
        var deviceID = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = routeAddress
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return deviceID
    }

    private func getOutputVolume() -> Float32 {
        var volume: Float32 = 0.5
        var size = UInt32(MemoryLayout.size(ofValue: volume))
        var address = volumeAddress
        AudioObjectGetPropertyData(defaultDeviceID, &address, 0, nil, &size, &volume)
        return volume
    }

    private func setOutputVolume(_ volume: Float32) -> OSStatus {
        var outputVolume = volume
        let shouldMute = outputVolume == 0.0
        if isMuted != shouldMute {
            _ = setMute(muted: shouldMute)
        }

        let size = UInt32(MemoryLayout.size(ofValue: outputVolume))
        var address = volumeAddress
        return AudioObjectSetPropertyData(defaultDeviceID, &address, 0, nil, size, &outputVolume)
    }

    private var isMuted: Bool? {
        var muteVal: UInt32 = 0
        var size = UInt32(MemoryLayout.size(ofValue: muteVal))
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(defaultDeviceID, &address, 0, nil, &size, &muteVal) == noErr else { return nil }
        return muteVal != 0
    }

    private func setMute(muted: Bool) -> OSStatus {
        var muteVal: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout.size(ofValue: muteVal))
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectSetPropertyData(defaultDeviceID, &address, 0, nil, size, &muteVal)
    }
}
