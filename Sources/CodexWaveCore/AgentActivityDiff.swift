import Foundation

public struct AgentActivityTransition: Equatable, Sendable {
    public let started: [WatchedAgent]
    public let finished: [WatchedAgent]
    public let activeCounts: [WatchedAgent: Int]

    public init(
        started: [WatchedAgent],
        finished: [WatchedAgent],
        activeCounts: [WatchedAgent: Int]
    ) {
        self.started = started
        self.finished = finished
        self.activeCounts = activeCounts
    }
}

public enum AgentActivityDiff {
    /// Diff process snapshots by agent rather than by PID. CLI wrappers often
    /// spawn a child executable, so a single run can legitimately have two PIDs.
    public static func transition(
        from previous: [Int32: WatchedAgent],
        to current: [Int32: WatchedAgent]
    ) -> AgentActivityTransition {
        let previousCounts = counts(in: previous)
        let currentCounts = counts(in: current)

        let started = WatchedAgent.allCases.filter {
            previousCounts[$0, default: 0] == 0 && currentCounts[$0, default: 0] > 0
        }
        let finished = WatchedAgent.allCases.filter {
            previousCounts[$0, default: 0] > 0 && currentCounts[$0, default: 0] == 0
        }

        return AgentActivityTransition(
            started: started,
            finished: finished,
            activeCounts: currentCounts
        )
    }

    private static func counts(in snapshot: [Int32: WatchedAgent]) -> [WatchedAgent: Int] {
        snapshot.values.reduce(into: [:]) { counts, agent in
            counts[agent, default: 0] += 1
        }
    }
}
