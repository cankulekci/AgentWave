import XCTest
import CodexWaveCore

final class AgentActivityDiffTests: XCTestCase {
    func testTracksConcurrentAgentsIndependently() {
        let previous: [Int32: WatchedAgent] = [10: .codex, 20: .claude]
        let current: [Int32: WatchedAgent] = [20: .claude]

        let transition = AgentActivityDiff.transition(from: previous, to: current)

        XCTAssertEqual(transition.finished, [.codex])
        XCTAssertEqual(transition.started, [])
        XCTAssertEqual(transition.activeCounts, [.claude: 1])
    }

    func testWrapperChildDoesNotCreateFalseFinish() {
        let previous: [Int32: WatchedAgent] = [10: .codex, 11: .codex]
        let current: [Int32: WatchedAgent] = [11: .codex]

        let transition = AgentActivityDiff.transition(from: previous, to: current)

        XCTAssertEqual(transition.finished, [])
        XCTAssertEqual(transition.activeCounts, [.codex: 1])
    }

    func testAgentFinishesWhenItsLastProcessLeaves() {
        let transition = AgentActivityDiff.transition(
            from: [10: .codex, 11: .codex],
            to: [:]
        )

        XCTAssertEqual(transition.finished, [.codex])
        XCTAssertEqual(transition.activeCounts, [:])
    }
}
