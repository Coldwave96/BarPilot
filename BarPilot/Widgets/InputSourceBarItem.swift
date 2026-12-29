//
//  InputSourceBarItem.swift
//  BarPilot
//
//  Created by Daniel Apatin on 22.04.2018.
//  Copyright © 2018 Anton Palgunov. All rights reserved.
//

import Carbon
import Cocoa

class InputSourceBarItem: CustomButtonTouchBarItem {
    private let notificationCenter: CFNotificationCenter
    private let buttonSize = NSSize(width: 21, height: 21)

    init(identifier: NSTouchBarItem.Identifier) {
        notificationCenter = CFNotificationCenterGetDistributedCenter()
        super.init(identifier: identifier, title: "⏳")
        showLoadingPlaceholder()

        observeInputSourceChangedNotification()
        textInputSourceDidChange()

        actions.append(ItemAction(trigger: .singleTap) { [weak self] in
            self?.switchInputSource()
        })
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        CFNotificationCenterRemoveEveryObserver(notificationCenter, Unmanaged.passUnretained(self).toOpaque())
    }

    private func textInputSourceDidChange() {
        let currentSource = TISCopyCurrentKeyboardInputSource().takeRetainedValue()

        var iconImage: NSImage?
        if let imageURL = currentSource.iconImageURL,
           let loaded = NSImage(contentsOf: imageURL) {
            iconImage = loaded
        } else if let iconRef = currentSource.iconRef {
            iconImage = AMR_NSImageFromIconRef(iconRef)
        }

        if let iconImage {
            iconImage.size = buttonSize
            image = iconImage
            title = ""
        } else {
            image = nil
            title = currentSource.name
        }
    }

    private func switchInputSource() {
        let currentSource = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else { return }

        let inputSources = list.filter {
            $0.category == TISInputSource.keyboardCategory && $0.isSelectable
        }
        guard inputSources.count > 1 else { return }

        let currentIndex = inputSources.firstIndex { $0.id == currentSource.id } ?? -1
        let next = inputSources[(currentIndex + 1) % inputSources.count]
        TISSelectInputSource(next)
    }

    private func observeInputSourceChangedNotification() {
        let callback: CFNotificationCallback = { _, observer, _, _, _ in
            guard let observer else { return }
            let item = Unmanaged<InputSourceBarItem>.fromOpaque(observer).takeUnretainedValue()
            DispatchQueue.main.async { [weak item] in
                item?.textInputSourceDidChange()
            }
        }

        CFNotificationCenterAddObserver(
            notificationCenter,
            Unmanaged.passUnretained(self).toOpaque(),
            callback,
            kTISNotifySelectedKeyboardInputSourceChanged,
            nil,
            .deliverImmediately
        )
    }
}

private extension TISInputSource {
    static var keyboardCategory: String {
        kTISCategoryKeyboardInputSource as String
    }

    private func property(_ key: CFString) -> AnyObject? {
        guard let raw = TISGetInputSourceProperty(self, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(raw).takeUnretainedValue()
    }

    var id: String {
        property(kTISPropertyInputSourceID) as? String ?? ""
    }

    var name: String {
        property(kTISPropertyLocalizedName) as? String ?? ""
    }

    var category: String {
        property(kTISPropertyInputSourceCategory) as? String ?? ""
    }

    var isSelectable: Bool {
        property(kTISPropertyInputSourceIsSelectCapable) as? Bool ?? false
    }

    var iconImageURL: URL? {
        property(kTISPropertyIconImageURL) as? URL
    }

    var iconRef: IconRef? {
        guard let raw = TISGetInputSourceProperty(self, kTISPropertyIconRef) else { return nil }
        return OpaquePointer(raw)
    }
}
