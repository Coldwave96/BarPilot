//
//  BasicView.swift
//  BarPilot
//
//  Created by Fedor Zaitsev on 3/29/20.
//  Copyright © 2020 Anton Palgunov. All rights reserved.
//

import AppKit

class BasicView: NSCustomTouchBarItem {
    private var swipeItems: [SwipeItem] = []
    private var prevPositions: [Int: CGFloat] = [2: 0, 3: 0, 4: 0]
    // Legacy gestures: 2-finger volume, 3-finger brightness.
    private var legacyPrevPositions: [Int: CGFloat] = [2: 0, 3: 0]
    var legacyGesturesEnabled = false

    init(identifier: NSTouchBarItem.Identifier, items: [NSTouchBarItem], swipeItems: [SwipeItem]) {
        super.init(identifier: identifier)
        self.swipeItems = swipeItems
        let stackView = NSStackView(views: items.compactMap(\.view))
        stackView.spacing = TouchBarMetrics.itemSpacing
        stackView.orientation = .horizontal
        view = stackView
        installGestures()
    }

    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func installGestures() {
        for fingerCount in 2 ... 4 {
            let pan = NSPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
            pan.numberOfTouchesRequired = fingerCount
            pan.allowedTouchTypes = .direct
            view.addGestureRecognizer(pan)
        }
    }

    @objc private func handlePan(_ sender: NSPanGestureRecognizer) {
        guard let targetView = sender.view else { return }
        let position = sender.location(in: targetView).x
        gestureHandler(position: position, fingers: sender.numberOfTouchesRequired, state: sender.state)
    }

    private func gestureHandler(position: CGFloat, fingers: Int, state: NSGestureRecognizer.State) {
        switch state {
        case .began:
            prevPositions[fingers] = position
            if legacyPrevPositions[fingers] != nil {
                legacyPrevPositions[fingers] = position
            }
        case .changed:
            guard legacyGesturesEnabled, let prevPos = legacyPrevPositions[fingers] else { return }
            let threshold: CGFloat = fingers == 2 ? 10 : 15
            guard abs(position - prevPos) > threshold else { return }
            if fingers == 2 {
                HIDPostAuxKey(position > prevPos ? NX_KEYTYPE_SOUND_UP : NX_KEYTYPE_SOUND_DOWN)
            } else if fingers == 3 {
                HIDPostAuxKey(position > prevPos ? NX_KEYTYPE_BRIGHTNESS_UP : NX_KEYTYPE_BRIGHTNESS_DOWN)
            }
            legacyPrevPositions[fingers] = position
        case .ended:
            let start = prevPositions[fingers] ?? position
            let offset = position - start
            #if DEBUG
            print("gesture ended \(offset) \(fingers)")
            #endif
            for item in swipeItems {
                item.processEvent(offset: offset, fingers: fingers)
            }
        default:
            break
        }
    }
}
