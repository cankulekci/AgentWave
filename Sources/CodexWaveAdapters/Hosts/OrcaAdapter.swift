import AppKit
import CodexWaveCore
import Foundation

/// Orca (onorca.dev) exposes its runtime through the bundled `orca` CLI. The
/// adapter polls `orca worktree ps --json` and diffs the agent rows.
///
/// Verified against stablyai/orca @ ea6a6d6 `src/shared/runtime-worktree-contracts.ts`:
/// `RuntimeWorktreePsResult.worktrees[]` carries `path`, `status`
/// (`active|working|permission|done|inactive`) and `agents[]` rows with
/// `paneKey`, `parentPaneKey`, `state` (`working|blocked|waiting|done`),
/// `agentType`, `interrupted`, `mainAgent?.outcome`. The CLI prints the RPC
/// envelope `{id, ok, result, _meta: {runtimeId}}` or, without a runtime,
/// `{ok:false, error:{code:"runtime_unavailable"}}`.
@MainActor
public final class OrcaAdapter: IntegrationAdapter {
    nonisolated public static let bundleIdentifier = "com.stablyai.orca"
    nonisolated public static let fallbackBinary = URL(fileURLWithPath: "/Applications/Orca.app/Contents/Resources/bin/orca")
    nonisolated public static let workingInterval: TimeInterval = 2
    nonisolated public static let idleInterval: TimeInterval = 5

    nonisolated public static var defaultRuntimeMetadataURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("orca/orca-runtime.json")
    }

    /// The CLI inside the app bundle. PATH is never consulted.
    nonisolated public static func locateBinary() -> URL? {
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            let bundled = app.appendingPathComponent("Contents/Resources/bin/orca")
            if FileManager.default.isExecutableFile(atPath: bundled.path) { return bundled }
        }
        return FileManager.default.isExecutableFile(atPath: fallbackBinary.path) ? fallbackBinary : nil
    }

    public struct Configuration {
        public var binary: @Sendable () -> URL?
        public var runtimeMetadataURL: URL
        public var saltDirectory: URL
        public var runner: CommandRunning
        public var clock: AsyncClock
        public var workingInterval: TimeInterval
        public var idleInterval: TimeInterval
        public var commandTimeout: TimeInterval

        public init(binary: @escaping @Sendable () -> URL? = { OrcaAdapter.locateBinary() },
                    runtimeMetadataURL: URL = OrcaAdapter.defaultRuntimeMetadataURL,
                    saltDirectory: URL = CodexNotifyHook.applicationSupportDirectory,
                    runner: CommandRunning = CommandRunner(),
                    clock: AsyncClock = SystemClock(),
                    workingInterval: TimeInterval = OrcaAdapter.workingInterval,
                    idleInterval: TimeInterval = OrcaAdapter.idleInterval,
                    commandTimeout: TimeInterval = CommandRunner.defaultTimeout) {
            self.binary = binary
            self.runtimeMetadataURL = runtimeMetadataURL
            self.saltDirectory = saltDirectory
            self.runner = runner
            self.clock = clock
            self.workingInterval = workingInterval
            self.idleInterval = idleInterval
            self.commandTimeout = commandTimeout
        }
    }

    public let id = IntegrationID.orca
    public private(set) var health: AdapterHealth = .notInstalled {
        didSet { if health != oldValue { onHealth?(health) } }
    }
    public var onEvent: ((CodexNotifyEvent) -> Void)?
    public var onSnapshot: (([CodexNotifyEvent]) -> Void)?
    public var onConnectionLost: (() -> Void)?
    public var onHealth: ((AdapterHealth) -> Void)?

    public private(set) var pollCount = 0
    /// True while at least one agent is `working`; selects the 2 s interval.
    public private(set) var anyWorking = false
    public var nextInterval: TimeInterval { anyWorking ? configuration.workingInterval : configuration.idleInterval }

    private let configuration: Configuration
    private var factory: HostEventFactory?
    private var pollTask: Task<Void, Never>?
    private var polling = false
    private var connected = false
    private var hasConnectedBefore = false
    /// Hashed pane key → last state. Raw identifiers are not kept.
    private var tracked: [String: TrackedRow] = [:]

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public func probe() async -> AdapterHealth {
        guard configuration.binary() != nil else {
            if !connected { health = .notInstalled }
            return .notInstalled
        }
        if connected { return health }
        health = .installed
        return .installed
    }

    public func start() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                await self.pollOnce()
                let interval = self.nextInterval
                do { try await self.configuration.clock.sleep(for: interval) } catch { break }
            }
        }
    }

    public func stop() {
        pollTask?.cancel()
        pollTask = nil
        if connected {
            connected = false
            tracked.removeAll()
            onConnectionLost?()
        }
        health = configuration.binary() == nil ? .notInstalled : .installed
    }

    public func perform(_ action: SetupAction) async -> Result<Void, Error> {
        switch action {
        case .connect:
            start()
            return .success(())
        case .disconnect:
            stop()
            return .success(())
        case .pair, .forget:
            return .failure(AdapterError.unsupportedAction)
        }
    }

    /// One `orca worktree ps --json` round. Never runs concurrently with itself.
    public func pollOnce() async {
        guard !polling else { return }
        polling = true
        defer { polling = false }
        pollCount += 1
        guard let binary = configuration.binary() else {
            lose(health: .notInstalled)
            return
        }
        let output: CommandOutput
        do {
            output = try await configuration.runner.run(binary, arguments: ["worktree", "ps", "--json"],
                                                        timeout: configuration.commandTimeout)
        } catch {
            lose(health: .failed("orca command failed"))
            return
        }
        guard let envelope = try? JSONSerialization.jsonObject(with: output.standardOutput) as? [String: Any] else {
            lose(health: .failed("orca returned unreadable output"))
            return
        }
        if (envelope["ok"] as? Bool) != true {
            let code = (envelope["error"] as? [String: Any])?["code"] as? String
            lose(health: code == "runtime_unavailable" ? .installed : .failed("orca command failed"))
            return
        }
        guard let result = envelope["result"] as? [String: Any] else {
            lose(health: .failed("orca returned unreadable output"))
            return
        }
        let runtimeID = (envelope["_meta"] as? [String: Any])?["runtimeId"] as? String ?? "orca"
        apply(result: result, runtimeID: runtimeID)
    }

    private func lose(health newHealth: AdapterHealth) {
        if connected {
            connected = false
            tracked.removeAll()
            onConnectionLost?()
        }
        anyWorking = false
        health = newHealth
    }

    private func ensureFactory() -> HostEventFactory? {
        if let factory { return factory }
        guard let made = try? HostEventFactory(integration: .orca, saltDirectory: configuration.saltDirectory) else {
            health = .failed("identity salt is unavailable")
            return nil
        }
        factory = made
        return made
    }

    private func apply(result: [String: Any], runtimeID: String) {
        guard let factory = ensureFactory() else { return }
        let worktrees = result["worktrees"] as? [[String: Any]] ?? []
        let isSnapshot = !connected
        var events: [CodexNotifyEvent] = []
        var seen: Set<String> = []
        var working = false

        for worktree in worktrees {
            let project = (worktree["path"] as? String).flatMap(CodexNotifyEvent.sanitizedProjectName)
                ?? (worktree["repo"] as? String)
            for agent in worktree["agents"] as? [[String: Any]] ?? [] {
                guard let paneKey = agent["paneKey"] as? String, !paneKey.isEmpty else { continue }
                let key = factory.hasher.session(paneKey)
                seen.insert(key)
                let engine = EngineMapping.integration(for: agent["agentType"] as? String)
                let parent = agent["parentPaneKey"] as? String
                let startedAt = HostDate.parse(agent["stateStartedAt"])
                let previous = tracked[key]

                switch Self.state(for: agent) {
                case .active(let state):
                    if state == .running { working = true }
                    events.append(factory.make(state: state, rawInstance: runtimeID, rawSession: paneKey, engine: engine,
                                               rawParent: parent, rawRequestID: state == .waitingApproval ? paneKey : nil,
                                               project: project, startedAt: startedAt))
                    tracked[key] = TrackedRow(state: state)
                case .interrupted:
                    // Cancelled exactly once: only when the row was active a moment ago.
                    if let previous, previous.state.isActive {
                        events.append(factory.make(state: .cancelled, rawInstance: runtimeID, rawSession: paneKey,
                                                   engine: engine, rawParent: parent, project: project))
                    }
                    tracked.removeValue(forKey: key)
                case .idle:
                    // Idle with its terminal open: no row. A row that just settled leaves silently.
                    if let previous, previous.state.isActive {
                        events.append(factory.make(state: .ended, rawInstance: runtimeID, rawSession: paneKey,
                                                   engine: engine, rawParent: parent, project: project, replayed: true))
                    }
                    tracked.removeValue(forKey: key)
                }
            }
        }

        // Vanished while active: the agent (or its pane) went away mid-turn.
        for (key, row) in tracked where !seen.contains(key) && row.state.isActive {
            events.append(Self.vanished(factory: factory, runtimeID: runtimeID, hashedSession: key))
            tracked.removeValue(forKey: key)
        }
        for key in tracked.keys where !seen.contains(key) { tracked.removeValue(forKey: key) }

        anyWorking = working
        if isSnapshot {
            connected = true
            health = .connected(since: configuration.clock.now)
            let firstConnect = !hasConnectedBefore
            hasConnectedBefore = true
            onSnapshot?(SnapshotReplayMarking.mark(events, firstConnect: firstConnect))
        } else {
            events.forEach { onEvent?($0) }
        }
    }

    /// The pane key is gone, so the hashed session is reused as-is.
    nonisolated private static func vanished(factory: HostEventFactory, runtimeID: String, hashedSession: String) -> CodexNotifyEvent {
        var event = factory.make(state: .ended, rawInstance: runtimeID, rawSession: "vanished")
        event.session = hashedSession
        return event
    }

    enum RowState: Equatable {
        case active(SessionState)
        case interrupted
        case idle
    }

    /// `working` → running; `waiting`/`blocked` (Orca's permission bucket, the
    /// `PermissionRequest` hook maps to `waiting`) → waiting_approval; `done`
    /// is interrupted or idle.
    nonisolated static func state(for agent: [String: Any]) -> RowState {
        switch (agent["state"] as? String)?.lowercased() {
        case "working": return .active(.running)
        case "waiting", "blocked": return .active(.waitingApproval)
        default:
            if agent["interrupted"] as? Bool == true { return .interrupted }
            if let main = agent["mainAgent"] as? [String: Any],
               let outcome = main["outcome"] as? String, outcome == "cancellation" || outcome == "interruption" {
                return .interrupted
            }
            return .idle
        }
    }
}
