import XCTest
import CodexWaveCore
@testable import CodexWave

final class FeedbackCoordinatorTests: XCTestCase {
    @MainActor
    func testApprovalWakesTheCompletionGroupingWindow() async throws {
        let coordinator = makeCoordinator()
        defer { coordinator.clear() }
        let delivered = expectation(description: "Approval delivered during the completion grouping window")
        var observed: [SignalKind] = []
        coordinator.onStatus = { kind, _, _, _ in
            observed.append(kind)
            if kind == .approval { delivered.fulfill() }
        }

        coordinator.submit(request(.success))
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(coordinator.pending.first?.kind, .success)
        coordinator.submit(request(.approval))

        await fulfillment(of: [delivered], timeout: 0.4)
        XCTAssertEqual(observed.first, .approval)
    }

    @MainActor
    func testApprovalOvertakesAnAnimationStartingDuringDelivery() async {
        let coordinator = makeCoordinator()
        coordinator.groupCompletions = false
        coordinator.backlight.isAvailable = true
        coordinator.animator.mayStartLight = { true }
        defer {
            coordinator.onStatus = nil
            coordinator.clear()
        }
        let delivered = expectation(description: "Approval delivered before the overtaken animation ends")
        coordinator.onStatus = { kind, _, _, _ in
            if kind == .success {
                coordinator.submit(self.request(.approval))
            } else if kind == .approval {
                delivered.fulfill()
            }
        }

        coordinator.submit(request(.success, light: true))

        await fulfillment(of: [delivered], timeout: 0.4)
    }

    @MainActor
    private func makeCoordinator() -> FeedbackCoordinator {
        let coordinator = FeedbackCoordinator()
        let recoveryDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        coordinator.backlight = KeyboardBacklightController(recoveryDirectory: recoveryDirectory)
        coordinator.animator = AnimationEngine()
        coordinator.animator.controller = coordinator.backlight
        coordinator.ambientEnabled = false
        return coordinator
    }

    private func request(_ kind: SignalKind, light: Bool = false) -> FeedbackRequest {
        FeedbackRequest(kind: kind, source: .notify, subject: "Agent", detail: "Task",
                        profile: SignalProfile(light: light, sound: false, hapticDuration: 0))
    }
}
