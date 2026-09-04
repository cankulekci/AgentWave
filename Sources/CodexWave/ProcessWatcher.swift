import Combine
import CodexWaveBridge
import CodexWaveCore
import Foundation

private final class AgentProcessScanner: @unchecked Sendable {
    private let watcher = ProcessWatcher()

    func snapshot(enabledAgents: Set<WatchedAgent>) -> [Int32: WatchedAgent] {
        var result: [Int32: WatchedAgent] = [:]
        watcher.enumerateProcesses { pid, path, arguments, _ in
            guard let agent = AgentProcessMatcher.matchedAgent(
                path: path,
                arguments: arguments,
                enabled: enabledAgents
            ) else { return }
            result[pid] = agent
        }
        return result
    }
}

@MainActor
final class CodexProcessWatcher: ObservableObject {
    static let defaultPollingInterval: TimeInterval = 2

    @Published private(set) var activeProcesses: [Int32: WatchedAgent] = [:]
    @Published private(set) var lastFinishedAt: Date?
    @Published private(set) var lastScanAt: Date?

    var onStarted: ((WatchedAgent) -> Void)?
    var onFinished: ((WatchedAgent) -> Void)?
    var onActivityChanged: (([WatchedAgent: Int]) -> Void)?

    private(set) var enabledAgents: Set<WatchedAgent> = WatchedAgent.defaultEnabled

    private let scanner = AgentProcessScanner()
    private var timer: Timer?
    private var scanInFlight = false
    private var rescanAfterCurrent = false
    private var generation: UInt64 = 0

    var isRunning: Bool { !activeProcesses.isEmpty }

    var activeCounts: [WatchedAgent: Int] {
        activeProcesses.values.reduce(into: [:]) { counts, agent in
            counts[agent, default: 0] += 1
        }
    }

    var activeAgents: [WatchedAgent] {
        WatchedAgent.allCases.filter { activeCounts[$0, default: 0] > 0 }
    }

    var activitySummary: String {
        let agents = activeAgents
        guard !agents.isEmpty else { return "No active agents" }
        if agents.count == 1, let agent = agents.first {
            let count = activeCounts[agent, default: 0]
            return count > 1 ? "\(agent.displayName) · \(count) processes" : agent.displayName
        }
        return "\(agents.count) agents active"
    }

    func start(pollingInterval: TimeInterval = 2) {
        stop(clearSnapshot: false)
        requestPoll()

        timer = Timer.scheduledTimer(withTimeInterval: pollingInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.requestPoll()
            }
        }
        timer?.tolerance = pollingInterval / 4
    }

    func stop(clearSnapshot: Bool = true) {
        timer?.invalidate()
        timer = nil
        generation &+= 1
        scanInFlight = false
        rescanAfterCurrent = false
        if clearSnapshot, !activeProcesses.isEmpty {
            activeProcesses = [:]
            onActivityChanged?([:])
        }
    }

    func updateEnabledAgents(_ agents: Set<WatchedAgent>) {
        enabledAgents = agents
        let filtered = activeProcesses.filter { agents.contains($0.value) }
        if filtered != activeProcesses {
            activeProcesses = filtered
            onActivityChanged?(activeCounts)
        }
        if timer != nil {
            if scanInFlight {
                rescanAfterCurrent = true
            } else {
                requestPoll()
            }
        }
    }

    private func requestPoll() {
        guard !scanInFlight else { return }
        scanInFlight = true
        let requestedGeneration = generation
        let enabled = enabledAgents
        let scanner = scanner

        Task.detached(priority: .utility) { [weak self] in
            let snapshot = scanner.snapshot(enabledAgents: enabled)
            await self?.receive(snapshot, generation: requestedGeneration)
        }
    }

    private func receive(_ snapshot: [Int32: WatchedAgent], generation requestedGeneration: UInt64) {
        guard generation == requestedGeneration else { return }
        scanInFlight = false
        let filtered = snapshot.filter { enabledAgents.contains($0.value) }
        apply(filtered)
        if rescanAfterCurrent, timer != nil {
            rescanAfterCurrent = false
            requestPoll()
        }
    }

    private func apply(_ snapshot: [Int32: WatchedAgent]) {
        let transition = AgentActivityDiff.transition(from: activeProcesses, to: snapshot)
        let changed = snapshot != activeProcesses
        activeProcesses = snapshot
        lastScanAt = Date()

        guard changed else { return }
        onActivityChanged?(transition.activeCounts)

        for agent in transition.started {
            onStarted?(agent)
        }
        for agent in transition.finished {
            lastFinishedAt = Date()
            onFinished?(agent)
        }
    }
}
