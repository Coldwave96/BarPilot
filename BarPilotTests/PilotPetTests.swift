import AppKit
import Combine
import XCTest

final class PilotPetTests: XCTestCase {
    func testAllSpeciesAndPosesHaveValid16x16FramesAndMaxTwelveFPS() {
        for species in PetSpecies.allCases {
            XCTAssertFalse(species.localizedName.isEmpty, "\(species) must have a display name")
            let preview = PilotPetRenderer.previewImage(species: species)
            XCTAssertEqual(preview.size, NSSize(width: 24, height: 24))

            for pose in PetVisualPose.allCases {
                let frames = PilotPetRenderer.frames(for: species, pose: pose)
                XCTAssertEqual(PilotPetRenderer.frameCount(for: species, pose: pose), frames.count, "\(species).\(pose) frameCount mismatch")
                XCTAssertGreaterThanOrEqual(frames.count, 2, "\(species).\(pose) must have at least 2 frames")
                XCTAssertLessThanOrEqual(frames.count, 4, "\(species).\(pose) must have at most 4 frames")

                let interval = PilotPetRenderer.frameInterval(for: pose, species: species)
                XCTAssertLessThanOrEqual(1.0 / interval, PilotPetRenderer.maxFPS, "\(species).\(pose) exceeds 12 FPS cap")

                for (index, matrix) in frames.enumerated() {
                    XCTAssertEqual(matrix.count, PilotPetRenderer.gridHeight, "\(species).\(pose) frame \(index) row count")
                    for (row, line) in matrix.enumerated() {
                        XCTAssertEqual(line.count, PilotPetRenderer.gridWidth, "\(species).\(pose) frame \(index) row \(row) width")
                    }
                    let image = PilotPetRenderer.cgImage(species: species, pose: pose, frame: index)
                    XCTAssertEqual(image.width, 16)
                    XCTAssertEqual(image.height, 16)
                }
            }
        }
    }

    func testIdleBehaviorControllerRoamsBouncesClampsAndHandlesPetting() {
        var controller = PetIdleBehaviorController()
        let habitatWidth: CGFloat = 120
        let maxX = habitatWidth - PetIdleBehaviorController.spriteSize - PetIdleBehaviorController.edgeInset

        XCTAssertEqual(controller.x, PetIdleBehaviorController.edgeInset)
        XCTAssertEqual(controller.pose, .idleStand)

        // Advance initial 2 stand ticks -> roll 0.30 chooses walkRight.
        for _ in 0 ..< 2 {
            controller.tick(habitatWidth: habitatWidth, randomUnit: { 0.30 })
        }
        XCTAssertEqual(controller.activity, .walkRight)
        XCTAssertEqual(controller.pose, .walk)
        XCTAssertFalse(controller.facingLeft)

        // Walk right until hitting the right habitat wall and reversing direction.
        var reversed = false
        for _ in 0 ..< 60 {
            controller.tick(habitatWidth: habitatWidth, randomUnit: { 0.30 })
            XCTAssertGreaterThanOrEqual(controller.x, PetIdleBehaviorController.edgeInset)
            XCTAssertLessThanOrEqual(controller.x, maxX)
            if controller.activity == .walkLeft {
                reversed = true
                XCTAssertTrue(controller.facingLeft)
                break
            }
        }
        XCTAssertTrue(reversed, "Pet must bounce and flip direction at the right edge")

        // Narrow habitat clamps safely and switches to in-place animations instead of walking.
        controller.clamp(habitatWidth: 36)
        XCTAssertLessThanOrEqual(controller.x, 36 - PetIdleBehaviorController.spriteSize - PetIdleBehaviorController.edgeInset)
        for _ in 0 ..< 20 {
            controller.tick(habitatWidth: 36, randomUnit: { 0.10 })
        }
        XCTAssertNotEqual(controller.pose, .walk, "Narrow habitat must use in-place poses")

        // Triggering petting lasts 9 ticks and returns cleanly to stand.
        controller.triggerPetting()
        XCTAssertEqual(controller.pose, .petted)
        for _ in 0 ..< 8 {
            controller.tick(habitatWidth: habitatWidth, randomUnit: { 0.99 })
            XCTAssertEqual(controller.pose, .petted)
        }
        controller.tick(habitatWidth: habitatWidth, randomUnit: { 0.99 })
        XCTAssertEqual(controller.pose, .idleStand)
    }

    func testDirectedMovementStopsAtTapAndClampsAtHabitatEdge() {
        var controller = PetIdleBehaviorController()
        controller.move(toward: 75)
        for _ in 0..<24 { controller.tick(habitatWidth: 120) }
        XCTAssertEqual(controller.x, 63)
        XCTAssertEqual(controller.activity, .stand)

        controller.move(toward: 0)
        for _ in 0..<24 { controller.tick(habitatWidth: 120) }
        XCTAssertEqual(controller.x, PetIdleBehaviorController.edgeInset)
        XCTAssertTrue(controller.facingLeft)
    }

    func testPilotPetDefaultWidthAndZeroFPSPowerSaving() {
        let store = StatusBusStore()
        let item = PilotPetTouchBarItem(identifier: .init("test.pilotPet"), store: store, species: .aviatorCat)
        let view = item.petView

        XCTAssertEqual(PilotPetTouchBarItem.defaultWidth, 120)
        XCTAssertEqual(view.frame.width, 120)
        XCTAssertFalse(view.isAnimating, "detached view must stay at 0 FPS")

        view.attachForTesting(inWindow: true, visible: true)
        XCTAssertTrue(view.isAnimating, "visible + awake + active view should animate")

        view.setScreenAwake(false)
        XCTAssertFalse(view.isAnimating, "screen sleep must stop timer (0 FPS)")
        view.setScreenAwake(true)
        XCTAssertTrue(view.isAnimating)

        view.setSystemAwake(false)
        XCTAssertFalse(view.isAnimating, "system sleep must stop timer (0 FPS)")
        view.setSystemAwake(true)
        XCTAssertTrue(view.isAnimating)

        view.setSessionActive(false)
        XCTAssertFalse(view.isAnimating, "inactive session / lock screen must stop timer (0 FPS)")
        view.setSessionActive(true)
        XCTAssertTrue(view.isAnimating)

        view.setWindowOcclusionVisible(false)
        XCTAssertFalse(view.isAnimating, "occluded view must stop timer (0 FPS)")
        view.setWindowOcclusionVisible(true)
        XCTAssertTrue(view.isAnimating)

        view.attachForTesting(inWindow: false, visible: false)
        XCTAssertFalse(view.isAnimating, "detached view must stop timer (0 FPS)")
    }

    func testPilotPetDisplaysStatusBusStatesHandlesTapAndReleasesWhileAnimating() {
        let store = StatusBusStore()
        var hapticCount = 0

        weak var weakItem: PilotPetTouchBarItem?
        autoreleasepool {
            let item = PilotPetTouchBarItem(
                identifier: .init("test.pilotPet.lifecycle"),
                store: store,
                species: .shiba,
                onPetHaptic: { hapticCount += 1 }
            )
            weakItem = item
            let view = item.petView
            view.attachForTesting(inWindow: true, visible: true)

            XCTAssertEqual(view.currentPose, .idleStand)
            XCTAssertEqual(view.displayedText, "")

            item.previewTap(at: NSPoint(x: 85, y: 15))
            XCTAssertEqual(view.currentPose, .walk)
            XCTAssertEqual(hapticCount, 0)
            item.previewTap(at: NSPoint(x: 15, y: 15))
            XCTAssertEqual(view.currentPose, .petted)
            XCTAssertEqual(hapticCount, 1)

            // StatusBus updates drive non-idle poses & labels; tapping without an app does not pet.
            store.update(state: .working, label: "Building")
            XCTAssertEqual(view.currentPose, .working)
            XCTAssertEqual(view.displayedText, "Building")

            view.handleTap()
            XCTAssertEqual(hapticCount, 1, "Tap during active task without app must not trigger idle petting")

            store.update(state: .waiting, label: nil)
            XCTAssertEqual(view.currentPose, .waiting)
            XCTAssertEqual(view.displayedText, "WAIT")

            store.resetToIdle()
            XCTAssertEqual(view.displayedText, "")
        }
        XCTAssertNil(weakItem, "Animating PilotPetTouchBarItem must not retain itself via Timer or observers")
    }

    @MainActor func testSuccessfulTaskCelebratesAndUnlocksWithoutReplacingSelection() throws {
        let suite = "PilotPetTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = StatusBusStore()
        let collection = PetCollection(defaults: defaults, store: store)
        let view = PilotPetView(store: store, species: .miniBot, collection: collection)

        view.handleTap()
        XCTAssertEqual(collection.wornAccessory, .heartPin)

        store.update(state: .working, label: "Preview", source: "preview")
        store.update(state: .done, label: "Done", source: "preview")
        XCTAssertEqual(view.currentPose, .done)
        XCTAssertFalse(collection.isUnlocked(.flightStar))
        store.clearSource("preview")

        store.update(state: .waiting, label: "Agent", source: "agent")
        store.update(state: .working, label: "ping", source: "terminal")
        store.clearSource("terminal")
        XCTAssertFalse(view.isCelebrating)
        XCTAssertFalse(collection.isUnlocked(.flightStar))
        store.update(state: .working, label: "Build", source: "terminal")
        store.update(state: .done, label: "Build", source: "terminal")
        XCTAssertTrue(view.isCelebrating)
        XCTAssertEqual(view.displayedText, "Agent")
        XCTAssertEqual(view.taskCount, 1)
        XCTAssertTrue(collection.isUnlocked(.flightStar))
        XCTAssertEqual(collection.wornAccessory, .heartPin)

        collection.equip(.flightStar)
        let reloaded = PetCollection(defaults: defaults, store: store)
        XCTAssertTrue(reloaded.isUnlocked(.heartPin))
        XCTAssertEqual(reloaded.wornAccessory, .flightStar)
        reloaded.equip(.none)
        XCTAssertEqual(PetCollection(defaults: defaults, store: store).wornAccessory, .none)
    }

    func testHabitatFallsBackToLocalTimeWhenForecastExpires() throws {
        var cache = WeatherSkyCache()
        let evening = try XCTUnwrap(Calendar.current.date(bySettingHour: 18, minute: 30, second: 0, of: Date()))
        XCTAssertEqual(cache.sky(at: evening), .sun)
        cache.record(.rain, at: evening)
        XCTAssertEqual(cache.sky(at: evening.addingTimeInterval(1800)), .rain)
        XCTAssertEqual(cache.sky(at: evening.addingTimeInterval(3600)), .night)
    }

    @MainActor func testBluetoothOutputIndicatorOnlyMonitorsVisibleOptedInPet() {
        let defaults = UserDefaults.standard
        let key = PetPreferences.bluetoothOutputDefaultsKey
        let originalValue = defaults.object(forKey: key)
        defer { defaults.set(originalValue, forKey: key) }
        defaults.removeObject(forKey: key)
        XCTAssertFalse(PetPreferences.showsBluetoothOutput)

        let route = CurrentValueSubject<Bool, Never>(false)
        var starts = 0
        var stops = 0
        let publisher = route.handleEvents(receiveSubscription: { _ in starts += 1 }, receiveCancel: { stops += 1 })
            .eraseToAnyPublisher()
        let store = StatusBusStore()
        let view = PilotPetView(store: store, species: .koi, bluetoothOutputPublisher: publisher)
        view.attachForTesting(inWindow: true, visible: true)
        XCTAssertEqual(starts, 0)
        XCTAssertFalse(view.isBluetoothOutputIndicatorVisible)

        PetPreferences.showsBluetoothOutput = true
        XCTAssertEqual(starts, 1)
        XCTAssertFalse(view.isBluetoothOutputIndicatorVisible)
        route.send(true)
        XCTAssertTrue(view.isBluetoothOutputIndicatorVisible)

        store.update(state: .working, label: "Build", source: "build")
        XCTAssertFalse(view.isBluetoothOutputIndicatorVisible)
        XCTAssertEqual(view.displayedText, "Build")
        store.clearSource("build")
        XCTAssertTrue(view.isBluetoothOutputIndicatorVisible)

        view.setSystemAwake(false)
        XCTAssertEqual(stops, 1)
        XCTAssertFalse(view.isBluetoothOutputIndicatorVisible)
        route.send(false)
        view.setSystemAwake(true)
        XCTAssertEqual(starts, 2)
        XCTAssertFalse(view.isBluetoothOutputIndicatorVisible)
        route.send(true)
        XCTAssertTrue(view.isBluetoothOutputIndicatorVisible)

        PetPreferences.showsBluetoothOutput = false
        XCTAssertEqual(stops, 2)
        XCTAssertFalse(view.isBluetoothOutputIndicatorVisible)
    }

    func testPilotPetCyclesTasksAndFallsBackWhenSelectionEnds() {
        let store = StatusBusStore()
        let view = PilotPetView(store: store, species: .miniBot)
        store.update(state: .waiting, label: "Agent", source: "agent")
        store.update(state: .working, label: "Build", source: "build")
        store.update(state: .error, label: "Lint", source: "lint")

        XCTAssertEqual(view.taskCount, 3)
        XCTAssertEqual(view.displayedText, "Agent")
        view.cycleTask(forward: true)
        XCTAssertEqual(view.displayedText, "Lint")
        view.cycleTask(forward: false)
        XCTAssertEqual(view.displayedText, "Agent")
        view.cycleTask(forward: false)
        XCTAssertEqual(view.displayedText, "Build")

        store.update(state: .done, label: "Build", source: "build")
        XCTAssertEqual(view.taskCount, 2)
        XCTAssertEqual(view.displayedText, "Agent")
    }

    func testPilotPetUpdatesSpeciesLiveOnlyWhenUnpinned() {
        let defaults = UserDefaults.standard
        let originalRaw = defaults.object(forKey: PetPreferences.speciesDefaultsKey)
        defer {
            if let originalRaw {
                defaults.set(originalRaw, forKey: PetPreferences.speciesDefaultsKey)
            } else {
                defaults.removeObject(forKey: PetPreferences.speciesDefaultsKey)
            }
        }

        PetPreferences.species = .aviatorCat
        let store = StatusBusStore()
        let unpinned = PilotPetTouchBarItem(identifier: .init("test.pilotPet.unpinned"), store: store)
        let pinned = PilotPetTouchBarItem(identifier: .init("test.pilotPet.pinned"), store: store, species: .penguin)
        XCTAssertEqual(unpinned.petView.species, .aviatorCat)
        XCTAssertEqual(pinned.petView.species, .penguin)

        PetPreferences.species = .miniBot
        XCTAssertEqual(unpinned.petView.species, .miniBot)
        XCTAssertEqual(pinned.petView.species, .penguin, "Explicitly pinned species must ignore preference changes")
    }

    func testKoiSwimmingAndEagleFlyingLocomotion() {
        XCTAssertEqual(PetSpecies.koi.locomotion, .swim)
        XCTAssertEqual(PetSpecies.eagle.locomotion, .fly)
        XCTAssertEqual(PetSpecies.aviatorCat.locomotion, .ground)
        XCTAssertEqual(PetSpecies.shiba.locomotion, .ground)

        for species in [PetSpecies.koi, PetSpecies.eagle] {
            XCTAssertEqual(PilotPetRenderer.frameCount(for: species, pose: .idleStand), 4)
            var controller = PetIdleBehaviorController()
            var seenNonZeroY = false
            var movedX = false
            let startX = controller.x
            for _ in 0 ..< 25 {
                controller.tick(habitatWidth: 120, locomotion: species.locomotion, randomUnit: { 0.50 })
                if controller.verticalOffset(for: species.locomotion) != 0 {
                    seenNonZeroY = true
                }
                if controller.x != startX {
                    movedX = true
                }
            }
            XCTAssertTrue(movedX, "\(species) should cruise horizontally across the habitat")
            XCTAssertTrue(seenNonZeroY, "\(species) should bob/soar vertically while moving")
        }
    }
}
