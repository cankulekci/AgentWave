import CodexWaveCore
import XCTest
@testable import CodexWave

final class MenuSessionVisibilityTests: XCTestCase {
    func testWaitingChildrenAndOrphansStayVisible() {
        let parent = session("parent")
        let grouped = session("grouped", parent: "parent")
        let approval = session("approval", parent: "parent", state: .waitingApproval)
        let input = session("input", parent: "parent", state: .waitingInput)
        let orphan = session("orphan", parent: "missing")
        let separateClient = session("separate", instance: "other", parent: "parent")

        let visible = MenuSessionVisibility.visibleSessions(in: [parent, grouped, approval, input, orphan, separateClient])

        XCTAssertEqual(visible, [parent, approval, input, orphan, separateClient])
    }

    private func session(_ id: String, instance: String = "local", parent: String? = nil,
                         state: SessionState = .running) -> ActivitySession {
        let key = SessionKey(integration: .codex, instance: instance, session: id)
        var session = ActivitySession(key: key, project: nil, state: state, source: .host)
        session.parent = parent
        return session
    }
}
