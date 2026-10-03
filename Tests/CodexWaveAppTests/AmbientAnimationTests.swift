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
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(animator.isAnimating)
        XCTAssertEqual(controller.getBrightness(), 0)
        // A later ordinary cancellation must not restore the old lit baseline.
        animator.cancel()
        XCTAssertEqual(controller.getBrightness(), 0)
        animator.playLoopingWave(intensity: 0.5)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(animator.isLooping)
        XCTAssertGreaterThan(controller.getBrightness(), 0)
        animator.cancel()
        XCTAssertEqual(controller.getBrightness(), 0)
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
