import Combine
import CodexWaveBridge
import CodexWaveCore
import Foundation

private final class AgentProcessScanner: @unchecked Sendable {
    private let watcher = ProcessWatcher()
    // `stop()` can let a new scan start before the previous one returns.
    private let originsLock = NSLock()
    private var origins = ProcessOriginFilter()

    func snapshot(enabledAgents: Set<WatchedAgent>) -> [ProcessSessionSnapshot] {
        var result: [ProcessSessionSnapshot] = []
        watcher.enumerateProcesses { pid, path, arguments, _ in
            guard let agent = AgentProcessMatcher.matchedAgent(path: path, arguments: arguments, enabled: enabledAgents),
                  let birth = ProcessIdentity.startIdentifier(processID: pid) else { return }
            let session = ActivitySession(agent: agent, processID: pid, birth: birth,
                                          project: ProcessIdentity.projectName(processID: pid),
                                          source: .process, ownerBundleID: ProcessIdentity.ownerBundleID(processID: pid))
            result.append(ProcessSessionSnapshot(session: session, ancestors: ProcessIdentity.ancestors(processID: pid),
                hasControllingTerminal: ProcessIdentity.hasControllingTerminal(processID: pid) ?? true))
        }
        // Drop other apps' background probes before grouping, so they never show as Running or Ended.
        let tracked = originsLock.withLock { origins.userInitiated(result) }
        return SessionProcessPolicy.roots(tracked)
    }
}

@MainActor
final class CodexProcessWatcher: ObservableObject {
    nonisolated static let defaultPollingInterval: TimeInterval = 2
    @Published private(set) var lastScanAt: Date?
    var onSnapshot: (([ProcessSessionSnapshot]) -> Void)?
    private var enabledAgents = WatchedAgent.defaultEnabled
    private let scanner = AgentProcessScanner()
    private var timer: Timer?
    private var scanInFlight = false
    private var generation: UInt64 = 0

    func start(pollingInterval: TimeInterval = defaultPollingInterval) {
        stop()
        requestPoll()
        timer = Timer.scheduledTimer(withTimeInterval: pollingInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.requestPoll() }
        }
        timer?.tolerance = pollingInterval / 4
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        generation &+= 1
        scanInFlight = false
    }

    func updateEnabledAgents(_ agents: Set<WatchedAgent>) {
        enabledAgents = agents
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

    private func receive(_ snapshot: [ProcessSessionSnapshot], generation requestedGeneration: UInt64) {
        guard generation == requestedGeneration else { return }
        scanInFlight = false
        lastScanAt = Date()
        onSnapshot?(snapshot.filter { $0.session.integration.watchedAgent.map(enabledAgents.contains) == true })
    }
}
