import CodexWaveCore
import Foundation

/// How CodexWave reaches a Superset host-service. The real transport speaks
/// tRPC over HTTP and the `/events` WebSocket; tests inject a fake.
public protocol SupersetTransport: Sendable {
    /// `terminalAgents.list`: live terminal agent bindings.
    func listTerminalAgents() async throws -> [[String: Any]]
    /// Chat v3 `listSessions`. Throwing disables chat tracking for this connection.
    func listChatSessions() async throws -> [[String: Any]]
    /// `/events` WebSocket messages, decoded.
    func eventStream() -> AsyncThrowingStream<[String: Any], Error>
    /// `/chat-v3/sessions/:sessionId/stream` envelopes, decoded.
    func chatStream(sessionID: String) -> AsyncThrowingStream<[String: Any], Error>
}

/// `~/.superset/host/<organizationId>/manifest.json`, written by the desktop
/// app's host-service (superset-sh/superset @ 84fa11a
/// `apps/desktop/src/main/lib/host-service-manifest.ts`): `{pid, endpoint,
/// authToken, startedAt, organizationId}`.
public struct SupersetManifest: Equatable, Sendable {
    public var pid: Int
    public var endpoint: URL
    public var authToken: String
    public var startedAt: Double
    public var organizationID: String

    public var instanceIdentity: String { "\(organizationID):\(pid):\(startedAt)" }

    public static func parse(_ data: Data) -> SupersetManifest? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pid = (object["pid"] as? NSNumber)?.intValue,
              let endpoint = (object["endpoint"] as? String).flatMap(URL.init(string:)),
              let token = object["authToken"] as? String, !token.isEmpty,
              let startedAt = (object["startedAt"] as? NSNumber)?.doubleValue,
              let organization = object["organizationId"] as? String else { return nil }
        return SupersetManifest(pid: pid, endpoint: endpoint, authToken: token, startedAt: startedAt, organizationID: organization)
    }
}

public enum SupersetDiscovery {
    public static var defaultHomeDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["SUPERSET_HOME_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".superset")
    }

    public static func manifests(home: URL, fileManager: FileManager = .default) -> [SupersetManifest] {
        let hostDirectory = home.appendingPathComponent("host")
        guard let organizations = try? fileManager.contentsOfDirectory(at: hostDirectory, includingPropertiesForKeys: nil) else { return [] }
        return organizations.sorted { $0.path < $1.path }.compactMap { directory in
            guard let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")) else { return nil }
            return SupersetManifest.parse(data)
        }
    }

    /// The manifest of a host-service whose process is still alive.
    public static func live(home: URL, fileManager: FileManager = .default,
                            isAlive: (Int) -> Bool = SupersetDiscovery.processIsAlive) -> SupersetManifest? {
        manifests(home: home, fileManager: fileManager).first { isAlive($0.pid) }
    }

    public static func processIsAlive(_ pid: Int) -> Bool {
        guard pid > 1, pid <= Int(Int32.max) else { return false }
        return kill(pid_t(pid), 0) == 0 || errno == EPERM
    }
}

/// tRPC over HTTP (`/trpc/<procedure>`, superjson envelope) plus the `/events`
/// and Chat v3 WebSockets, all on the loopback endpoint from the manifest.
public final class LocalSupersetTransport: SupersetTransport, @unchecked Sendable {
    public let endpoint: URL
    private let token: String
    private let client: LocalHTTPClient

    public init(endpoint: URL, token: String, client: LocalHTTPClient = LocalHTTPClient()) throws {
        self.endpoint = try LocalEndpointPolicy.validate(endpoint)
        self.token = token
        self.client = client
    }

    private var headers: [String: String] { ["Authorization": "Bearer \(token)"] }

    /// `{"result":{"data":{"json":…}}}` with superjson, `{"result":{"data":…}}` without.
    static func unwrapTRPC(_ object: Any) -> Any? {
        guard let dictionary = object as? [String: Any], let result = dictionary["result"] as? [String: Any] else { return nil }
        guard let data = result["data"] else { return nil }
        if let wrapped = data as? [String: Any], wrapped.keys.contains("json"), wrapped.count <= 2 { return wrapped["json"] }
        return data
    }

    public func listTerminalAgents() async throws -> [[String: Any]] {
        let object = try await client.getJSON(endpoint.appendingPathComponent("trpc/terminalAgents.list"), headers: headers)
        guard let rows = Self.unwrapTRPC(object) as? [[String: Any]] else { throw AdapterError.invalidResponse }
        return rows
    }

    public func listChatSessions() async throws -> [[String: Any]] {
        var components = URLComponents(url: endpoint.appendingPathComponent("chat-v3/trpc/listSessions"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "input", value: #"{"json":{"limit":200}}"#)]
        guard let url = components.url else { throw AdapterError.invalidResponse }
        let object = try await client.getJSON(url, headers: headers)
        let payload = Self.unwrapTRPC(object)
        if let rows = payload as? [[String: Any]] { return rows }
        if let wrapped = payload as? [String: Any], let rows = wrapped["sessions"] as? [[String: Any]] { return rows }
        throw AdapterError.invalidResponse
    }

    private func socketURL(path: String) -> URL? {
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.scheme = endpoint.scheme == "https" ? "wss" : "ws"
        components?.path = (endpoint.path.hasSuffix("/") ? String(endpoint.path.dropLast()) : endpoint.path) + path
        // Browsers cannot set headers on an upgrade, so Superset's socket routes
        // also read the bearer from `token`; the header is sent as well.
        components?.queryItems = [URLQueryItem(name: "token", value: token)]
        return components?.url
    }

    private func socketStream(path: String) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { continuation in
            guard let url = socketURL(path: path), let socket = try? LocalWebSocketClient(url: url, session: client.session, headers: headers) else {
                continuation.finish(throwing: AdapterError.remoteEndpoint)
                return
            }
            socket.connect()
            let pump = Task {
                do {
                    for try await text in socket.messages() {
                        if let object = jsonDictionary(text) { continuation.yield(object) }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                pump.cancel()
                socket.close()
            }
        }
    }

    public func eventStream() -> AsyncThrowingStream<[String: Any], Error> {
        socketStream(path: "/events")
    }

    public func chatStream(sessionID: String) -> AsyncThrowingStream<[String: Any], Error> {
        let encoded = sessionID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? sessionID
        return socketStream(path: "/chat-v3/sessions/\(encoded)/stream")
    }
}

/// Superset desktop. Terminal agents are tracked for attribution; their hook
/// vocabulary (`Start`/`Stop`/`PermissionRequest`/`Failed`/`Attached`/`Detached`,
/// `packages/host-service/src/events/map-event-type.ts`) is deliberately coarse:
/// `PermissionRequest` also covers `PreToolUse`, so it only means running here,
/// and `Stop` means the turn ended, not that it succeeded. Chat v3 turns carry
/// real results.
@MainActor
public final class SupersetAdapter: IntegrationAdapter {
    nonisolated public static let tokenAccount = "superset.token"
    nonisolated public static let bundleIdentifiers = IntegrationID.superset.hostBundleIDs

    public struct Configuration {
        public var homeDirectory: URL
        public var saltDirectory: URL
        public var secretStore: SecretStore
        public var client: LocalHTTPClient
        public var transportFactory: @Sendable (SupersetManifest) throws -> SupersetTransport
        public var isProcessAlive: @Sendable (Int) -> Bool
        public var clock: AsyncClock
        public var backoff: BackoffPolicy
        public var random: @Sendable () -> Double
        public var chatPollInterval: TimeInterval

        public init(homeDirectory: URL = SupersetDiscovery.defaultHomeDirectory,
                    saltDirectory: URL = CodexNotifyHook.applicationSupportDirectory,
                    secretStore: SecretStore = KeychainSecretStore(),
                    client: LocalHTTPClient = LocalHTTPClient(),
                    transportFactory: (@Sendable (SupersetManifest) throws -> SupersetTransport)? = nil,
                    isProcessAlive: @escaping @Sendable (Int) -> Bool = SupersetDiscovery.processIsAlive,
                    clock: AsyncClock = SystemClock(),
                    backoff: BackoffPolicy = BackoffPolicy(),
                    random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) },
                    chatPollInterval: TimeInterval = 5) {
            self.homeDirectory = homeDirectory
            self.saltDirectory = saltDirectory
            self.secretStore = secretStore
            self.client = client
            self.transportFactory = transportFactory ?? { manifest in
                try LocalSupersetTransport(endpoint: manifest.endpoint, token: manifest.authToken, client: client)
            }
            self.isProcessAlive = isProcessAlive
            self.clock = clock
            self.backoff = backoff
            self.random = random
            self.chatPollInterval = chatPollInterval
        }
    }

    public let id = IntegrationID.superset
    public private(set) var health: AdapterHealth = .notInstalled {
        didSet { if health != oldValue { onHealth?(health) } }
    }
    public var onEvent: ((CodexNotifyEvent) -> Void)?
    public var onSnapshot: (([CodexNotifyEvent]) -> Void)?
    public var onConnectionLost: (() -> Void)?
    public var onHealth: ((AdapterHealth) -> Void)?

    private let configuration: Configuration
    private let supervisor: ConnectionSupervisor
    private var factory: HostEventFactory?
    private var instanceIdentity = "superset"
    /// Hashed terminal key → state.
    private var terminals: [String: TrackedRow] = [:]
    /// Hashed chat key → state.
    private var chats: [String: TrackedRow] = [:]
    private var chatTasks: [String: Task<Void, Never>] = [:]
    private var settledChatTurns: Set<String> = []

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        supervisor = ConnectionSupervisor(clock: configuration.clock, policy: configuration.backoff, random: configuration.random)
        supervisor.onConnectionLost = { [weak self] in
            guard let self else { return }
            self.resetTracking()
            if self.health.isConnected { self.health = .connecting }
            self.onConnectionLost?()
        }
    }

    private func resetTracking() {
        terminals.removeAll()
        chats.removeAll()
        chatTasks.values.forEach { $0.cancel() }
        chatTasks.removeAll()
    }

    func discover() -> SupersetManifest? {
        SupersetDiscovery.live(home: configuration.homeDirectory, isAlive: configuration.isProcessAlive)
    }

    public func probe() async -> AdapterHealth {
        let hostDirectory = configuration.homeDirectory.appendingPathComponent("host")
        guard FileManager.default.fileExists(atPath: hostDirectory.path) || !SupersetDiscovery.manifests(home: configuration.homeDirectory).isEmpty else {
            if !health.isConnected { health = .notInstalled }
            return .notInstalled
        }
        if health.isConnected { return health }
        if let manifest = discover(), let rejection = LocalEndpointPolicy.health(for: manifest.endpoint) {
            health = rejection
            return rejection
        }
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
        resetTracking()
        health = FileManager.default.fileExists(atPath: configuration.homeDirectory.path) ? .installed : .notInstalled
        if wasConnected { onConnectionLost?() }
    }

    public func perform(_ action: SetupAction) async -> Result<Void, Error> {
        switch action {
        case .connect: start(); return .success(())
        case .disconnect: stop(); return .success(())
        case .forget:
            stop()
            do { try configuration.secretStore.delete(Self.tokenAccount) } catch { return .failure(error) }
            return .success(())
        case .pair: return .failure(AdapterError.unsupportedAction)
        }
    }

    // MARK: Session

    private func ensureFactory() -> HostEventFactory? {
        if let factory { return factory }
        guard let made = try? HostEventFactory(integration: .superset, saltDirectory: configuration.saltDirectory) else {
            health = .failed("identity salt is unavailable")
            return nil
        }
        factory = made
        return made
    }

    private func runSession(_ link: ConnectionLink) async throws {
        guard let manifest = discover() else {
            health = FileManager.default.fileExists(atPath: configuration.homeDirectory.path) ? .installed : .notInstalled
            throw AdapterError.notInstalled
        }
        if let rejection = LocalEndpointPolicy.health(for: manifest.endpoint) {
            health = rejection
            supervisor.stop()
            throw AdapterError.remoteEndpoint
        }
        guard let factory = ensureFactory() else { throw AdapterError.secretUnavailable }
        instanceIdentity = manifest.instanceIdentity
        // The manifest is the source of truth; the keychain copy lets the UI know a token exists.
        if (try? configuration.secretStore.read(Self.tokenAccount)) != manifest.authToken {
            try? configuration.secretStore.write(manifest.authToken, account: Self.tokenAccount)
        }
        let transport = try configuration.transportFactory(manifest)
        health = .connecting

        var snapshot = try await applyTerminalList(try await transport.listTerminalAgents(), factory: factory)
        var chatEnabled = true
        do {
            snapshot += applyChatList(try await transport.listChatSessions(), factory: factory)
        } catch {
            chatEnabled = false
        }
        link.markConnected()
        health = .connected(since: configuration.clock.now)
        onSnapshot?(SnapshotReplayMarking.mark(snapshot, firstConnect: link.isFirstConnect))

        defer { resetTracking() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor [weak self] in
                for try await message in transport.eventStream() {
                    try Task.checkCancellation()
                    guard let self else { return }
                    try await self.handle(message, transport: transport, factory: factory)
                }
                throw LocalHTTPError.streamClosed
            }
            if chatEnabled {
                group.addTask { @MainActor [weak self] in
                    while !Task.isCancelled {
                        guard let self else { return }
                        try await self.configuration.clock.sleep(for: self.configuration.chatPollInterval)
                        guard let sessions = try? await transport.listChatSessions() else { continue }
                        self.applyChatList(sessions, factory: factory).forEach { self.onEvent?($0) }
                        self.ensureChatStreams(transport: transport, factory: factory, sessions: sessions)
                    }
                }
                ensureChatStreams(transport: transport, factory: factory, sessions: try await transport.listChatSessions())
            }
            try await group.next()
            group.cancelAll()
        }
    }

    // MARK: Terminal agents

    /// `Start` → running; `PermissionRequest` → running (it also covers PreToolUse);
    /// `Failed` → failed; `Stop`/`Detached` → ended; `Attached` is a booted, idle agent.
    nonisolated static func terminalState(forEventType type: String?) -> SessionState? {
        switch type {
        case "Start", "PermissionRequest": return .running
        case "Failed": return .failed
        case "Stop", "Detached": return .ended
        default: return nil
        }
    }

    private func applyTerminalList(_ bindings: [[String: Any]], factory: HostEventFactory) async throws -> [CodexNotifyEvent] {
        var events: [CodexNotifyEvent] = []
        var present: Set<String> = []
        for binding in bindings {
            guard let terminalID = binding["terminalId"] as? String, !terminalID.isEmpty else { continue }
            let key = factory.hasher.session(terminalID)
            present.insert(key)
            let ended = binding["endedAt"] != nil && !(binding["endedAt"] is NSNull)
            let state = ended ? nil : Self.terminalState(forEventType: binding["lastEventType"] as? String)
            if let event = terminalTransition(terminalID: terminalID, agentID: binding["agentId"] as? String,
                                              agentSessionID: binding["agentSessionId"] as? String, to: state,
                                              startedAt: HostDate.parse(binding["startedAt"]), factory: factory) {
                events.append(event)
            }
        }
        for (key, row) in terminals where !present.contains(key) {
            if row.state.isActive {
                events.append(factory.make(state: .ended, rawInstance: instanceIdentity, hashedSession: key, replayed: true))
            }
            terminals.removeValue(forKey: key)
        }
        return events
    }

    private func terminalTransition(terminalID: String, agentID: String?, agentSessionID: String?, to state: SessionState?,
                                    startedAt: Date? = nil, factory: HostEventFactory) -> CodexNotifyEvent? {
        let key = factory.hasher.session(terminalID)
        let previous = terminals[key]
        let engine = EngineMapping.integration(for: agentID)
        func make(_ state: SessionState, replayed: Bool = false) -> CodexNotifyEvent {
            factory.make(state: state, rawInstance: instanceIdentity, rawSession: terminalID, engine: engine,
                         rawEngineSession: agentSessionID, startedAt: startedAt, replayed: replayed)
        }
        guard let state else {
            terminals.removeValue(forKey: key)
            if let previous, previous.state.isActive { return make(.ended, replayed: true) }
            return nil
        }
        if state.isTerminal {
            terminals.removeValue(forKey: key)
            // `Stop` for a turn we never saw start is history, not news. A failure always counts.
            if previous == nil, state != .failed { return nil }
            return make(state)
        }
        if previous?.state == state { return nil }
        terminals[key] = TrackedRow(state: state)
        return make(state)
    }

    private func handle(_ message: [String: Any], transport: SupersetTransport, factory: HostEventFactory) async throws {
        switch message["type"] as? String {
        case "agent:lifecycle":
            guard let terminalID = message["terminalId"] as? String else { return }
            let agent = message["agent"] as? [String: Any]
            let state = Self.terminalState(forEventType: message["eventType"] as? String)
            if let event = terminalTransition(terminalID: terminalID, agentID: agent?["agentId"] as? String,
                                              agentSessionID: agent?["sessionId"] as? String, to: state, factory: factory) {
                onEvent?(event)
            }
        case "terminal:lifecycle":
            guard message["eventType"] as? String == "exit", let terminalID = message["terminalId"] as? String else { return }
            if let event = terminalTransition(terminalID: terminalID, agentID: nil, agentSessionID: nil, to: .ended, factory: factory) {
                onEvent?(event)
            }
        case "agent:bindings-changed":
            if let bindings = try? await transport.listTerminalAgents() {
                try await applyTerminalList(bindings, factory: factory).forEach { onEvent?($0) }
            }
        default:
            return
        }
    }

    // MARK: Chat v3

    struct ChatSession {
        var id: String
        var status: String?
        var harness: String?
        var harnessSessionID: String?
        var title: String?

        init?(_ object: [String: Any]) {
            guard let id = (object["id"] as? String) ?? (object["sessionId"] as? String), !id.isEmpty else { return nil }
            self.id = id
            let state = object["state"] as? [String: Any] ?? object
            status = state["status"] as? String
            harness = state["harness"] as? String
            harnessSessionID = state["harnessSessionId"] as? String
            title = (state["title"] as? String) ?? (object["title"] as? String)
        }

        var isActive: Bool { ["starting", "running", "awaiting_input"].contains(status ?? "") }
    }

    /// `starting`/`running` → running, `awaiting_input` → waiting_input; everything else is no row.
    nonisolated static func chatState(forStatus status: String?) -> SessionState? {
        switch status {
        case "starting", "running": return .running
        case "awaiting_input": return .waitingInput
        default: return nil
        }
    }

    /// Chat v3 turn verdicts (`packages/chat/src/protocol/envelope.ts`).
    nonisolated static func chatState(forTurnStatus status: String?) -> SessionState? {
        switch status {
        case "running": return .running
        case "completed": return .completed
        case "failed": return .failed
        case "interrupted": return .cancelled
        default: return nil
        }
    }

    @discardableResult
    private func applyChatList(_ rows: [[String: Any]], factory: HostEventFactory) -> [CodexNotifyEvent] {
        var events: [CodexNotifyEvent] = []
        var present: Set<String> = []
        for row in rows {
            guard let session = ChatSession(row) else { continue }
            let key = factory.hasher.session("chat:\(session.id)")
            present.insert(key)
            if let event = chatTransition(session, to: Self.chatState(forStatus: session.status), turn: nil, factory: factory) {
                events.append(event)
            }
        }
        for (key, row) in chats where !present.contains(key) {
            if row.state.isActive {
                events.append(factory.make(state: .ended, rawInstance: instanceIdentity, hashedSession: key, replayed: true))
            }
            chats.removeValue(forKey: key)
            chatTasks[key]?.cancel()
            chatTasks.removeValue(forKey: key)
        }
        return events
    }

    private func chatTransition(_ session: ChatSession, to state: SessionState?, turn: String?, factory: HostEventFactory) -> CodexNotifyEvent? {
        let key = factory.hasher.session("chat:\(session.id)")
        let previous = chats[key]
        func make(_ state: SessionState, replayed: Bool = false) -> CodexNotifyEvent {
            factory.make(state: state, rawInstance: instanceIdentity, rawSession: "chat:\(session.id)",
                         engine: EngineMapping.integration(for: session.harness), rawEngineSession: session.harnessSessionID,
                         rawTurn: turn, project: session.title, replayed: replayed)
        }
        guard let state else {
            chats.removeValue(forKey: key)
            if let previous, previous.state.isActive { return make(.ended, replayed: true) }
            return nil
        }
        if state.isTerminal {
            chats.removeValue(forKey: key)
            if let turn {
                // A verdict is reported once per turn, however many frames repeat it.
                let settledKey = key + "/" + factory.hasher.turn(turn)
                guard !settledChatTurns.contains(settledKey) else { return nil }
                if settledChatTurns.count > 4096 { settledChatTurns.removeAll() }
                settledChatTurns.insert(settledKey)
            }
            return make(state)
        }
        let hashedTurn = turn.map(factory.hasher.turn) ?? previous?.turn
        if previous?.state == state, previous?.turn == hashedTurn { return nil }
        chats[key] = TrackedRow(state: state, turn: hashedTurn)
        return make(state)
    }

    private func ensureChatStreams(transport: SupersetTransport, factory: HostEventFactory, sessions: [[String: Any]]) {
        for row in sessions {
            guard let session = ChatSession(row), session.isActive else { continue }
            let key = factory.hasher.session("chat:\(session.id)")
            guard chatTasks[key] == nil else { continue }
            chatTasks[key] = Task { @MainActor [weak self] in
                do {
                    for try await envelope in transport.chatStream(sessionID: session.id) {
                        try Task.checkCancellation()
                        guard let self else { return }
                        self.handleChatEnvelope(envelope, session: session, factory: factory)
                    }
                } catch {
                    // The stream closed or the socket failed; the poll loop restarts it when the session is still active.
                }
                self?.chatTasks.removeValue(forKey: key)
            }
        }
    }

    private func handleChatEnvelope(_ envelope: [String: Any], session: ChatSession, factory: HostEventFactory) {
        guard let event = envelope["event"] as? [String: Any] else { return }
        switch event["type"] as? String {
        case "turn":
            guard let turn = event["turn"] as? [String: Any] else { return }
            let state = Self.chatState(forTurnStatus: turn["status"] as? String)
            if let result = chatTransition(session, to: state, turn: turn["id"] as? String, factory: factory) { onEvent?(result) }
        case "session":
            guard let raw = event["session"] as? [String: Any], var updated = ChatSession(["id": session.id, "state": raw]) else { return }
            updated.harnessSessionID = updated.harnessSessionID ?? session.harnessSessionID
            updated.harness = updated.harness ?? session.harness
            if let result = chatTransition(updated, to: Self.chatState(forStatus: updated.status), turn: nil, factory: factory) { onEvent?(result) }
        default:
            return
        }
    }
}
