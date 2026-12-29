//
//  MuteBarItem.swift
//  BarPilot
//
//  Reactive mute toggle button synchronized with CoreAudio output volume and mute state.
//  Displays speaker.slash when muted and speaker.wave.1~3 when unmuted.
//

import AppKit
import CoreAudio

final class MuteBarItem: CustomButtonTouchBarItem {
    private var currentDeviceId = AudioObjectID(kAudioObjectUnknown)
    private var routeListener: AudioObjectPropertyListenerBlock?
    private var volumeListener: AudioObjectPropertyListenerBlock?
    private var muteListener: AudioObjectPropertyListenerBlock?
    private var currentSymbolName: String?

    private let audioQueue = DispatchQueue(label: "com.coldwave96.BarPilot.mute")

    init(identifier: NSTouchBarItem.Identifier) {
        super.init(identifier: identifier, title: "")

        actions.append(ItemAction(trigger: .singleTap) { [weak self] in
            self?.toggleMute()
        })

        routeListener = { [weak self] _, _ in self?.audioRouteChanged() }
        volumeListener = { [weak self] _, _ in self?.refreshIcon() }
        muteListener = { [weak self] _, _ in self?.refreshIcon() }

        currentDeviceId = CoreAudioOutput.defaultDeviceID
        if let routeListener {
            CoreAudioOutput.addListener(
                object: AudioObjectID(bitPattern: kAudioObjectSystemObject),
                address: CoreAudioOutput.routeAddress,
                block: routeListener
            )
        }
        addDeviceListeners()
        refreshIcon()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        removeDeviceListeners()
        if let routeListener {
            CoreAudioOutput.removeListener(
                object: AudioObjectID(bitPattern: kAudioObjectSystemObject),
                address: CoreAudioOutput.routeAddress,
                block: routeListener
            )
        }
    }

    private func audioRouteChanged() {
        removeDeviceListeners()
        currentDeviceId = CoreAudioOutput.defaultDeviceID
        addDeviceListeners()
        refreshIcon()
    }

    private func addDeviceListeners() {
        if let volumeListener {
            CoreAudioOutput.addListener(object: currentDeviceId, address: CoreAudioOutput.volumeAddress, block: volumeListener)
        }
        if let muteListener {
            CoreAudioOutput.addListener(object: currentDeviceId, address: CoreAudioOutput.muteAddress, block: muteListener)
        }
    }

    private func removeDeviceListeners() {
        if let volumeListener {
            CoreAudioOutput.removeListener(object: currentDeviceId, address: CoreAudioOutput.volumeAddress, block: volumeListener)
        }
        if let muteListener {
            CoreAudioOutput.removeListener(object: currentDeviceId, address: CoreAudioOutput.muteAddress, block: muteListener)
        }
    }

    private func refreshIcon() {
        let level = CoreAudioOutput.outputVolume(device: currentDeviceId)
        let muted = CoreAudioOutput.isMuted(device: currentDeviceId) ?? (level <= CoreAudioOutput.muteVolumeThreshold)
        let symbolName = DynamicSliderIcon.volumeSymbolName(level: level, muted: muted)
        guard symbolName != currentSymbolName else { return }
        currentSymbolName = symbolName
        image = IconLibrary.symbolImage(named: symbolName)
    }

    private func toggleMute() {
        let device = currentDeviceId
        audioQueue.async {
            // Execute CoreAudio IPC without capturing `self` strongly on a background queue.
            let targetDevice = device != AudioObjectID(kAudioObjectUnknown) ? device : CoreAudioOutput.defaultDeviceID
            guard CoreAudioOutput.canSetMute(device: targetDevice) else {
                DispatchQueue.main.async {
                    HIDPostAuxKey(NX_KEYTYPE_MUTE)
                }
                return
            }

            let currentlyMuted = CoreAudioOutput.isMuted(device: targetDevice) ?? false
            let currentVolume = CoreAudioOutput.outputVolume(device: targetDevice)
            let status: OSStatus
            switch CoreAudioOutput.nextMuteToggleAction(isMuted: currentlyMuted, volume: currentVolume) {
            case .mute:
                status = CoreAudioOutput.setMute(true, device: targetDevice)
            case let .unmute(restoreVolume):
                status = CoreAudioOutput.setMute(false, device: targetDevice)
                if let restoreVolume {
                    CoreAudioOutput.setOutputVolume(restoreVolume, device: targetDevice, syncMute: false)
                }
            }

            DispatchQueue.main.async { [weak self] in
                if status != noErr {
                    HIDPostAuxKey(NX_KEYTYPE_MUTE)
                }
                self?.refreshIcon()
            }
        }
    }
}
