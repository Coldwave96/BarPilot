import AppKit
import XCTest

final class PilotPetTests: XCTestCase {
    func testAllStatesHaveTwoToFour16x16FramesAndMaxTwelveFPS() {
        for state in PilotState.allCases {
            let frames = PilotPetRenderer.frames(for: state)
            XCTAssertGreaterThanOrEqual(frames.count, 2, "\(state) must have at least 2 frames")
            XCTAssertLessThanOrEqual(frames.count, 4, "\(state) must have at most 4 frames")

            let interval = PilotPetRenderer.frameInterval(for: state)
            let fps = 1.0 / interval
            XCTAssertLessThanOrEqual(fps, PilotPetRenderer.maxFPS, "\(state) exceeds 12 FPS cap")
            XCTAssertLessThanOrEqual(fps, 12.0)

            for (index, matrix) in frames.enumerated() {
                XCTAssertEqual(matrix.count, PilotPetRenderer.gridHeight, "\(state) frame \(index) row count")
                for (row, line) in matrix.enumerated() {
                    XCTAssertEqual(line.count, PilotPetRenderer.gridWidth, "\(state) frame \(index) row \(row) width")
                }
                let image = PilotPetRenderer.cgImage(for: state, frame: index)
                XCTAssertEqual(image.width, 16)
                XCTAssertEqual(image.height, 16)
            }
        }
    }

    func testPomodoroTogglePauseResumeAndComplete() {
        var pomodoro = PilotPetPomodoro()
        XCTAssertEqual(pomodoro.duration, 1500)
        XCTAssertNil(pomodoro.formattedCountdown())

        let start = Date(timeIntervalSince1970: 1000)
        pomodoro.toggle(now: start)
        XCTAssertTrue(pomodoro.isRunning)
        XCTAssertEqual(pomodoro.formattedCountdown(at: start), "25:00")
        XCTAssertEqual(pomodoro.formattedCountdown(at: start.addingTimeInterval(65)), "23:55")

        // Pause
        pomodoro.toggle(now: start.addingTimeInterval(65))
        XCTAssertTrue(pomodoro.isPaused)
        XCTAssertEqual(pomodoro.formattedCountdown(at: start.addingTimeInterval(200)), "23:55")

        // Resume
        let resume = start.addingTimeInterval(200)
        pomodoro.toggle(now: resume)
        XCTAssertTrue(pomodoro.isRunning)
        XCTAssertFalse(pomodoro.tick(now: resume.addingTimeInterval(100)))
        XCTAssertTrue(pomodoro.tick(now: resume.addingTimeInterval(1435)))
        XCTAssertFalse(pomodoro.isRunning)
        XCTAssertFalse(pomodoro.isPaused)
        XCTAssertNil(pomodoro.formattedCountdown(at: resume.addingTimeInterval(1435)))
    }

    func testPilotPetDefaultWidthAndZeroFPSPowerSaving() {
        let store = StatusBusStore()
        let item = PilotPetTouchBarItem(identifier: .init("test.pilotPet"), store: store)
        let view = item.petView

        XCTAssertEqual(PilotPetTouchBarItem.defaultWidth, 90)
        XCTAssertEqual(view.frame.width, 90)
        XCTAssertFalse(view.isAnimating, "detached view must stay at 0 FPS")

        view.attachForTesting(inWindow: true, visible: true)
        XCTAssertTrue(view.isAnimating, "visible + awake + active view should animate")

        view.setScreenAwake(false)
        XCTAssertFalse(view.isAnimating, "screen sleep must stop timer (0 FPS)")
        view.setScreenAwake(true)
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

    func testPilotPetTapTogglesPomodoroWhenIdleWithoutApp() {
        let store = StatusBusStore()
        let item = PilotPetTouchBarItem(identifier: .init("test.pilotPet.tap"), store: store)
        let view = item.petView

        XCTAssertFalse(view.currentPomodoro.isRunning)
        view.handleTap()
        XCTAssertTrue(view.currentPomodoro.isRunning)
        XCTAssertEqual(view.displayedText, "25:00")

        view.handleTap()
        XCTAssertTrue(view.currentPomodoro.isPaused)
    }
}
