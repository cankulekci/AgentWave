import CodexWaveCore
import Foundation

/// ComposioHQ agent-orchestrator: a Go daemon on 127.0.0.1 (default port 3001)
/// that publishes `~/.ao/running.json` (`{pid, port, startedAt}`), serves
/// `GET /api/v1/sessions` and streams change-data-capture events at
/// `GET /api/v1/events?after=<seq>|latest` (SSE, `id: <seq>`, `event: <type>`,
/// `Last-Event-ID` resume, `event: heartbeat` every 10 s without an id).
///
/// Verified live against Agent Orchestrator 0.13.3 (5 Oct 2026): `after=latest` is
/// rejected (`INVALID_AFTER`), a cursor beyond the head falls back to the head
/// (`X-Ao-Event-After`), most `session_updated` payloads carry only `{"id"}`, REST
/// `activity` is an object while CDC `activity` is a string, and sessions name
/// their project by `projectId` (resolved through `GET /api/v1/projects`).
/// Also reviewed: ComposioHQ/agent-orchestrator @ ca9a083:
/// `backend/internal/httpd/events.go`, `controllers/sessions.go`,
/// `domain/session.go`, `domain/activity.go`, `domain/status.go`,
/// `config/config.go`, `runfile/runfile.go`, `storage/sqlite/migrations/0024_session_rename_cdc.sql`.
/// The loopback listener carries no authentication; only the LAN listener does.
@MainActor
public final class AgentOrchestratorAdapter: IntegrationAdapter {
    nonisolated public static let defaultPort = 3001
    /// A cursor beyond any real sequence; the daemon answers from its current head.
    nonisolated public static let headCursor = String(Int64.max)
    nonisolated public static var defaultStateDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ao")
    }

    public struct Configuration {
        public var stateDirectory: URL
        /// Overrides discovery through `running.json` (tests).
        public var baseURL: URL?
        public var saltDirectory: URL
        public var client: LocalHTTPClient
        public var clock: AsyncClock
        public var backoff: BackoffPolicy
        public var random: @Sendable () -> Double

        public init(stateDirectory: URL = AgentOrchestratorAdapter.defaultStateDirectory,
                    baseURL: URL? = nil,
                    saltDirectory: URL = CodexNotifyHook.applicationSupportDirectory,
                    client: LocalHTTPClient = LocalHTTPClient(),
                    clock: AsyncClock = SystemClock(),
                    backoff: BackoffPolicy = BackoffPolicy(),
                    random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) }) {
            self.stateDirectory = stateDirectory
            self.baseURL = baseURL
            self.saltDirectory = saltDirectory
            self.client = client
            self.clock = clock
            self.backoff = backoff
            self.random = random
        }
    }

    struct RunFile: Equatable {
        var pid: Int
        var port: Int
        var startedAt: String
        var instanceIdentity: String { "\(pid):\(startedAt)" }
    }

    /// What a session looked like the last time we saw it; raw ids are hashed on arrival.
    struct KnownSession {
        var engine: IntegrationID?
        var project: String?
        var rawEngineSession: String?
        var state: SessionState?
    }

    public let id = IntegrationID.agentOrchestrator
    public private(set) var health: AdapterHealth = .notInstalled {
        didSet { if health != oldValue { onHealth?(health) } }
    }
    public var onEvent: ((CodexNotifyEvent) -> Void)?
    public var onSnapshot: (([CodexNotifyEvent]) -> Void)?
    public var onConnectionLost: (() -> Void)?
    public var onHealth: ((AdapterHealth) -> Void)?

    /// Last CDC sequence seen; resumed with `after=` and `Last-Event-ID`.
    public private(set) var lastSequence: Int64?
    public private(set) var snapshotCount = 0
    public private(set) var ignoredEventCount = 0

    private let configuration: Configuration
    private let supervisor: ConnectionSupervisor
    private var factory: HostEventFactory?
    private var instanceIdentity = "agent-orchestrator"
    private var known: [String: KnownSession] = [:]
    private var projectNames: [String: String] = [:]

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        supervisor = ConnectionSupervisor(clock: configuration.clock, policy: configuration.backoff, random: configuration.random)
        supervisor.onConnectionLost = { [weak self] in
            guard let self else { return }
            self.known.removeAll()
            if self.health.isConnected { self.health = .connecting }
            self.onConnectionLost?()
        }
    }

    public func probe() async -> AdapterHealth {
        if configuration.baseURL == nil, !FileManager.default.fileExists(atPath: configuration.stateDirectory.path) {
            if !health.isConnected { health = .notInstalled }
            return .notInstalled
        }
        if health.isConnected { return health }
        health = .installed
        return .installed
    }

    public func start() {
        guard !supervisor.isRunning else { return }
        supervisor.start { [weak self] link in
            guard let self else { return }
            try await self.runSession(link)
        }
    }

    public func stop() {
        supervisor.stop()
        let wasConnected = health.isConnected
        known.removeAll()
        health = FileManager.default.fileExists(atPath: configuration.stateDirectory.path) || configuration.baseURL != nil ? .installed : .notInstalled
        if wasConnected { onConnectionLost?() }
    }

    public func perform(_ action: SetupAction) async -> Result<Void, Error> {
        switch action {
        case .connect: start(); return .success(())
        case .disconnect: stop(); return .success(())
        case .pair, .forget: return .failure(AdapterError.unsupportedAction)
        }
    }

    // MARK: Discovery

    func readRunFile() -> RunFile? {
        let url = configuration.stateDirectory.appendingPathComponent("running.json")
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = (object["pid"] as? NSNumber)?.intValue,
              let port = (object["port"] as? NSNumber)?.intValue, port > 0, port <= 65535 else { return nil }
        return RunFile(pid: pid, port: port, startedAt: object["startedAt"] as? String ?? "")
    }

    func resolveBaseURL() -> URL? {
        if let override = configuration.baseURL {
            instanceIdentity = override.absoluteString
            return LocalEndpointPolicy.isAllowed(override) ? override : nil
        }
        guard let runFile = readRunFile() else { return nil }
        instanceIdentity = runFile.instanceIdentity
        return URL(string: "http://127.0.0.1:\(runFile.port)")
    }

    // MARK: Session

    private func runSession(_ link: ConnectionLink) async throws {
        guard let base = resolveBaseURL() else {
            health = FileManager.default.fileExists(atPath: configuration.stateDirectory.path) ? .installed : .notInstalled
            throw AdapterError.notInstalled
        }
        guard let factory = ensureFactory() else { throw AdapterError.secretUnavailable }
        health = .connecting

        // Open the stream before taking the snapshot. The client buffers frames
        // from the moment it connects, so nothing that changes while the snapshot
        // is fetched is lost; those frames are applied after it.
        var components = URLComponents(url: base.appendingPathComponent("api/v1/events"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "after", value: lastSequence.map(String.init) ?? Self.headCursor)]
        guard let streamURL = components.url else { throw AdapterError.invalidResponse }
        let stream = configuration.client.events(streamURL, lastEventID: lastSequence.map(String.init))

        let snapshot = try await fetchSnapshot(base: base, factory: factory)
        link.markConnected()
        health = .connected(since: configuration.clock.now)
        snapshotCount += 1
        onSnapshot?(SnapshotReplayMarking.mark(snapshot, firstConnect: link.isFirstConnect))

        for try await frame in stream {
            try Task.checkCancellation()
            try await handle(frame, base: base, factory: factory)
        }
        throw LocalHTTPError.streamClosed
    }

    private func ensureFactory() -> HostEventFactory? {
        if let factory { return factory }
        guard let made = try? HostEventFactory(integration: .agentOrchestrator, saltDirectory: configuration.saltDirectory) else {
            health = .failed("identity salt is unavailable")
            return nil
        }
        factory = made
        return made
    }

    /// Project display names by id. Only the last path component of a name is kept.
    private func refreshProjectNames(base: URL) async {
        guard let object = try? await configuration.client.getJSON(base.appendingPathComponent("api/v1/projects")) else { return }
        let rows = ((object as? [String: Any])?["projects"] as? [[String: Any]]) ?? (object as? [[String: Any]]) ?? []
        var names: [String: String] = [:]
        for row in rows {
            guard let id = row["id"] as? String,
                  let name = (row["name"] as? String).flatMap(CodexNotifyEvent.sanitizedProjectName) else { continue }
            names[id] = name
        }
        if !names.isEmpty { projectNames = names }
    }

    private func fetchSnapshot(base: URL, factory: HostEventFactory) async throws -> [CodexNotifyEvent] {
        await refreshProjectNames(base: base)
        let object = try await configuration.client.getJSON(base.appendingPathComponent("api/v1/sessions"))
        guard let dictionary = object as? [String: Any],
              let sessions = dictionary["sessions"] as? [[String: Any]] else { throw AdapterError.invalidResponse }
        var events: [CodexNotifyEvent] = []
        var present: Set<String> = []
        for session in sessions {
            guard let sessionID = session["id"] as? String, !sessionID.isEmpty else { continue }
            present.insert(sessionID)
            if let event = absorb(session: session, id: sessionID, factory: factory, full: true) { events.append(event) }
        }
        // Rows we tracked that are no longer listed ended while we were not looking.
        for (sessionID, entry) in known where !present.contains(sessionID) {
            if let state = entry.state, state.isActive {
                events.append(factory.make(state: .ended, rawInstance: instanceIdentity, rawSession: sessionID,
                                           engine: entry.engine, project: entry.project))
            }
            known.removeValue(forKey: sessionID)
        }
        return events
    }

    /// Records the session's metadata and returns the event for its current state, if any.
    /// `full` snapshots report every row's current state; incremental refetches only report changes.
    private func absorb(session: [String: Any], id sessionID: String, factory: HostEventFactory, full: Bool = false) -> CodexNotifyEvent? {
        var entry = known[sessionID] ?? KnownSession()
        if let harness = session["harness"] as? String { entry.engine = EngineMapping.integration(for: harness) }
        if let path = session["workspacePath"] as? String, let project = CodexNotifyEvent.sanitizedProjectName(path) {
            entry.project = project
        } else if let projectID = session["projectId"] as? String, let name = projectNames[projectID] {
            entry.project = name
        }
        if let raw = (session["agentSessionId"] as? String) ?? (session["providerConversationId"] as? String), !raw.isEmpty {
            entry.rawEngineSession = raw
        }
        // REST sessions carry `{state, lastActivityAt}`; CDC payloads carry the bare string.
        let activity = ((session["activity"] as? [String: Any])?["state"] as? String) ?? (session["activity"] as? String)
        let terminated = session["isTerminated"] as? Bool ?? false
        let status = session["status"] as? String
        let state = Self.map(activity: activity, isTerminated: terminated, status: status)
        return transition(sessionID: sessionID, entry: entry, to: state, factory: factory,
                          startedAt: HostDate.parse(session["createdAt"]), full: full)
    }

    private func transition(sessionID: String, entry: KnownSession, to state: SessionState?, factory: HostEventFactory,
                            startedAt: Date? = nil, full: Bool = false) -> CodexNotifyEvent? {
        var entry = entry
        let previous = entry.state
        defer { known[sessionID] = entry }
        func make(_ state: SessionState, replayed: Bool = false) -> CodexNotifyEvent {
            factory.make(state: state, rawInstance: instanceIdentity, rawSession: sessionID, engine: entry.engine,
                         rawEngineSession: entry.rawEngineSession, project: entry.project, startedAt: startedAt, replayed: replayed)
        }
        guard let state else {
            // Idle, no signal, or a status we deliberately ignore: no row.
            entry.state = nil
            // Active → idle is how a turn ends in Agent Orchestrator 0.13.3 (observed
            // live). AO reports no outcome, so this is a visible Ended, never Completed.
            if let previous, previous.isActive { return make(.ended) }
            return nil
        }
        if state.isTerminal {
            entry.state = nil
            if previous == nil, state == .ended { return nil }
            guard previous != nil || state != .cancelled else { return nil }
            return make(state)
        }
        entry.state = state
        // A refetch that finds the same state is not news.
        if previous == state, !full { return nil }
        return make(state)
    }

    /// `activity.state` is authoritative: `active` → running, `waiting_input` →
    /// waiting_input, `blocked` (a permission or approval dialog) → waiting_approval,
    /// `exited` → ended, `idle` → no row. `isTerminated` → cancelled. The derived
    /// `status` is a fallback only, and its PR/CI/merge vocabulary is ignored.
    nonisolated static func map(activity: String?, isTerminated: Bool, status: String?) -> SessionState? {
        if isTerminated { return .cancelled }
        switch activity?.lowercased() {
        case "active": return .running
        case "waiting_input": return .waitingInput
        case "blocked": return .waitingApproval
        case "exited": return .ended
        case "idle": return nil
        default: break
        }
        switch status?.lowercased() {
        case "working": return .running
        case "needs_input": return .waitingInput
        case "exited": return .ended
        case "terminated": return .cancelled
        default: return nil
        }
    }

    // MARK: Stream

    private func handle(_ frame: SSEEvent, base: URL, factory: HostEventFactory) async throws {
        guard let idText = frame.id, let sequence = Int64(idText) else {
            // Heartbeats carry no id and never move the cursor.
            return
        }
        if let last = lastSequence, sequence > last + 1 {
            // Gap: the log was truncated or we missed frames. Refetch everything.
            lastSequence = sequence
            let snapshot = try await fetchSnapshot(base: base, factory: factory)
            snapshotCount += 1
            onSnapshot?(SnapshotReplayMarking.mark(snapshot, firstConnect: false))
            return
        }
        if let last = lastSequence, sequence <= last { return }
        lastSequence = sequence
        guard let name = frame.event, name.hasPrefix("session_") else {
            if frame.event != "cursor" { ignoredEventCount += 1 }
            return
        }
        guard let object = frame.jsonObject else { return }
        let sessionID = (object["sessionId"] as? String) ?? ((object["payload"] as? [String: Any])?["id"] as? String)
        guard let sessionID, !sessionID.isEmpty else { return }
        let payload = object["payload"] as? [String: Any] ?? [:]
        var entry = known[sessionID]
        // Most updates are change notices without state (`{"id": …}`). Read the
        // session instead of guessing, so a notice never ends a running row.
        let carriesState = payload["activity"] != nil || payload["isTerminated"] != nil
        if entry == nil || !carriesState {
            // A session we have never seen: fetch its metadata once.
            if let fetched = try? await configuration.client.getJSON(base.appendingPathComponent("api/v1/sessions/\(sessionID)")) as? [String: Any] {
                let session = (fetched["session"] as? [String: Any]) ?? fetched
                if session["projectId"].flatMap({ $0 as? String }).map({ projectNames[$0] == nil }) == true {
                    await refreshProjectNames(base: base)
                }
                if let event = absorb(session: session, id: sessionID, factory: factory) { onEvent?(event) }
                return
            }
            guard carriesState else { return }
            entry = entry ?? KnownSession()
        }
        let activity = payload["activity"] as? String
        let terminated = payload["isTerminated"] as? Bool ?? false
        let state = Self.map(activity: activity, isTerminated: terminated, status: nil)
        if let event = transition(sessionID: sessionID, entry: entry ?? KnownSession(), to: state, factory: factory) {
            onEvent?(event)
        }
    }
}
