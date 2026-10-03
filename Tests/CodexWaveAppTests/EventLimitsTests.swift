import XCTest
import CodexWaveCore
@testable import CodexWave

final class EventLimitsTests: XCTestCase {
    @MainActor
    func testBurstQueueIsBoundedAndPreservesApprovalPriority() {
        let coordinator = FeedbackCoordinator()
        coordinator.animator = AnimationEngine()
        func request(_ kind: SignalKind) -> FeedbackRequest {
            FeedbackRequest(kind: kind, source: .notify, subject: "Test", detail: "Test",
                            profile: SignalProfile(light: false, sound: false, hapticDuration: 0))
        }
        for _ in 0..<100 { coordinator.submit(request(.success)) }
        coordinator.submit(request(.approval))
        XCTAssertEqual(coordinator.pending.count, FeedbackCoordinator.maximumPending)
        XCTAssertEqual(coordinator.pending.first?.kind, .approval)
        XCTAssertEqual(coordinator.droppedSignals, 37)
        for _ in 0..<64 { coordinator.submit(request(.approval)) }
        coordinator.submit(request(.success))
        XCTAssertTrue(coordinator.pending.allSatisfy { $0.kind == .approval })
        XCTAssertEqual(coordinator.pending.count, FeedbackCoordinator.maximumPending)
        coordinator.clear()
    }

    @MainActor
    func testListenerDiscardsOversizedEventWithoutDeliveringIt() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let large = directory.appendingPathComponent("notify-large.json")
        try Data(repeating: 65, count: EventMailbox.maximumEventBytes + 1).write(to: large)
        let good = directory.appendingPathComponent("notify-good.json")
        try Data(#"{"type":"agent-turn-complete","project":"safe"}"#.utf8).write(to: good)
        let listener = NotifyListener(directory: directory)
        var projects: [String?] = []
        listener.drainPendingEvents { projects.append($0.project) }
        XCTAssertEqual(projects, ["safe"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: large.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: good.path))
    }
}
