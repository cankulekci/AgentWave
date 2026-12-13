import XCTest
@testable import CodexWave

final class AmbientAnimationTests: XCTestCase {
    @MainActor
    func testBlockedPreviewAndRunningWaveLeaveKeyboardUntouched() async throws {
        let controller = KeyboardBacklightController() // Uninitialized: simulated backend, no hardware writes.
        controller.setBrightness(0.6)
        let animator = AnimationEngine()
        animator.controller = controller
        animator.mayStartLight = { false }
        for looping in [false, true] {
            animator.play(.wave, looping: looping)
            try await Task.sleep(for: .milliseconds(30))
            XCTAssertFalse(animator.isAnimating)
            XCTAssertFalse(animator.isLooping)
            XCTAssertEqual(controller.getBrightness(), 0.6)
        }
    }

    @MainActor
    func testBrightRoomCancellationTurnsOffOwnedWaveAndCanResume() async throws {
        let controller = KeyboardBacklightController()
        controller.setBrightness(0.6)
        let animator = AnimationEngine()
        animator.controller = controller
        animator.mayStartLight = { true }
        animator.playLoopingWave(intensity: 0.5)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(animator.isLooping)
        animator.cancel(turnOff: true, stopHaptics: false)
        XCTAssertFalse(animator.isAnimating)
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(controller.getBrightness(), 0, "bright room fades the owned light out")
        XCTAssertFalse(animator.hasControl)
        // A later ordinary cancellation must not restore the old lit baseline.
        animator.cancel()
        XCTAssertEqual(controller.getBrightness(), 0)
        animator.playLoopingWave(intensity: 0.5)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(animator.isLooping)
        XCTAssertGreaterThan(controller.getBrightness(), 0)
        animator.cancel()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(controller.getBrightness(), 0)
    }

    @MainActor
    func testInterruptHoldsTheLevelAndTheNextSignalContinuesFromIt() async throws {
        let controller = KeyboardBacklightController()
        controller.setBrightness(0.0)
        let animator = AnimationEngine()
        animator.controller = controller
        animator.mayStartLight = { true }
        animator.play(.singlePulse, intensity: 1)
        try await Task.sleep(for: .milliseconds(300))
        let lit = controller.getBrightness()
        XCTAssertGreaterThan(lit, 0.2, "the pulse is near its peak")
        animator.interrupt()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(controller.getBrightness(), lit, accuracy: 0.05, "an interrupt holds the light instead of snapping back")
        XCTAssertTrue(animator.hasControl)
        animator.play(.wave, intensity: 1)
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertGreaterThan(controller.getBrightness(), 0.1, "the next signal starts from the held level, not from dark")
        animator.cancel()
        try await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(controller.getBrightness(), 0, accuracy: 0.0001, "cancel returns to the user's level")
        XCTAssertFalse(animator.hasControl)
    }

    @MainActor
    func testUnfollowedInterruptFadesHomeOnItsOwn() async throws {
        let controller = KeyboardBacklightController()
        controller.setBrightness(0.25)
        let animator = AnimationEngine()
        animator.controller = controller
        animator.mayStartLight = { true }
        animator.play(.singlePulse, intensity: 1)
        try await Task.sleep(for: .milliseconds(300))
        animator.interrupt()
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(controller.getBrightness(), 0.25, accuracy: 0.001)
        XCTAssertFalse(animator.hasControl)
    }

    @MainActor
    func testCancelFadesInsteadOfJumping() async throws {
        let controller = KeyboardBacklightController()
        controller.setBrightness(0.0)
        let animator = AnimationEngine()
        animator.controller = controller
        animator.mayStartLight = { true }
        animator.play(.singlePulse, intensity: 1)
        try await Task.sleep(for: .milliseconds(350))
        let lit = controller.getBrightness()
        animator.cancel()
        try await Task.sleep(for: .milliseconds(60))
        let midFade = controller.getBrightness()
        XCTAssertGreaterThan(midFade, 0.02, "the light is still fading, not snapped off")
        XCTAssertLessThan(midFade, lit)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(controller.getBrightness(), 0, accuracy: 0.0001)
    }

    @MainActor
    func testCancelledSensorCheckCannotStartLateAnimation() async throws {
        let controller = KeyboardBacklightController()
        controller.setBrightness(0.6)
        let animator = AnimationEngine()
        animator.controller = controller
        animator.mayStartLight = {
            try? await Task.sleep(for: .milliseconds(80))
            return true
        }
        animator.playLoopingWave(intensity: 0.5)
        await Task.yield()
        animator.cancel()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertFalse(animator.isAnimating)
        XCTAssertEqual(controller.getBrightness(), 0.6)
    }
}

final class BacklightRecoveryJournalTests: XCTestCase {
    func testFirstRecordWinsAndClearRemovesIt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cw-journal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let journal = BacklightRecoveryJournal(directory: dir)
        XCTAssertNil(journal.read())
        let original = BacklightRecoveryRecord(autoBrightness: true, idleDimTime: 10, brightness: 0.4, savedAt: Date(timeIntervalSince1970: 1))
        journal.recordIfAbsent(original)
        journal.recordIfAbsent(BacklightRecoveryRecord(autoBrightness: false, idleDimTime: 3600, brightness: 1, savedAt: Date()))
        XCTAssertEqual(journal.read(), original, "a later effect must not overwrite the user's real settings")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: journal.url.path)[.posixPermissions] as? Int, 0o600)
        journal.clear()
        XCTAssertNil(journal.read())
    }
}
