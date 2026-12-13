import AppKit
import CodexWaveCore
import Foundation

/// How CodexWave reaches a T3 Code environment. Verified over HTTP
/// (pingdotgg/t3code @ 4ee6bfd `packages/contracts/src/environmentHttp.ts`):
/// `GET /.well-known/t3/environment`, `POST /oauth/token` (form-encoded
/// token exchange), `GET /api/orchestration/shell` with the
/// `x-t3-orchestration-protocol: 2` header. Live updates ride the `/ws`
/// RPC socket (`orchestration.subscribeShell`), whose framing is assumed; see
/// `LocalT3Transport.assumedEffectRpcWebSocket`.
public protocol T3Transport: Sendable {
    func descriptor() async throws -> [String: Any]
    func exchangePairing(code: String) async throws -> String
    func shellSnapshot(accessToken: String) async throws -> [String: Any]
    func shellStream(accessToken: String, afterSequence: UInt64?) -> AsyncThrowingStream<[String: Any], Error>
}

public final class LocalT3Transport: T3Transport, @unchecked Sendable {
    public static let defaultBaseURL = URL(string: "http://127.0.0.1:3773")!
    public static let protocolVersion = 2
    public static let protocolHeader = "x-t3-orchestration-protocol"
    public static let protocolQuery = "orchestrationProtocol"
    public static let readScope = "orchestration:read"
    /// The WebSocket RPC framing could not be verified upstream. It follows
    /// Effect's `RpcServer` websocket protocol with JSON serialization:
    /// `{_tag:"Request", id, tag, payload, headers:[], traceId, spanId, sampled}`
    /// out; `{_tag:"Chunk", requestId, values:[…]}` / `{_tag:"Exit", …}` back.
    public static let assumedEffectRpcWebSocket = true

    public let baseURL: URL
    private let client: LocalHTTPClient

    public init(baseURL: URL = LocalT3Transport.defaultBaseURL, client: LocalHTTPClient = LocalHTTPClient()) throws {
        self.baseURL = try LocalEndpointPolicy.validate(baseURL)
        self.client = client
    }

    public func descriptor() async throws -> [String: Any] {
        guard let object = try await client.getJSON(baseURL.appendingPathComponent(".well-known/t3/environment")) as? [String: Any] else {
            throw AdapterError.invalidResponse
        }
        return object
    }

    public func exchangePairing(code: String) async throws -> String {
        let fields = [
            "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
            "subject_token": code,
            "subject_token_type": "urn:t3:params:oauth:token-type:environment-bootstrap",
            "requested_token_type": "urn:ietf:params:oauth:token-type:access_token",
            "scope": Self.readScope,
            "client_label": "CodexWave",
            "client_device_type": "desktop",
            "client_os": "macos"
        ]
        let object: Any
        do {
            object = try await client.postForm(baseURL.appendingPathComponent("oauth/token"), fields: fields)
        } catch LocalHTTPError.status(let code) where code == 400 || code == 401 || code == 403 {
            throw AdapterError.unauthorized
        }
        guard let dictionary = object as? [String: Any], let token = dictionary["access_token"] as? String, !token.isEmpty else {
            throw AdapterError.invalidResponse
        }
        return token
    }

    private func headers(_ token: String) -> [String: String] {
        ["Authorization": "Bearer \(token)", Self.protocolHeader: String(Self.protocolVersion)]
    }

    public func shellSnapshot(accessToken: String) async throws -> [String: Any] {
        let object: Any
        do {
            object = try await client.getJSON(baseURL.appendingPathComponent("api/orchestration/shell"), headers: headers(accessToken))
        } catch LocalHTTPError.status(let code) where code == 401 || code == 403 {
            throw AdapterError.unauthorized
        }
        guard let dictionary = object as? [String: Any] else { throw AdapterError.invalidResponse }
        return dictionary
    }

    public func shellStream(accessToken: String, afterSequence: UInt64?) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { continuation in
            let pump = Task {
                do {
                    let ticket = try await self.webSocketTicket(accessToken)
                    var components = URLComponents(url: self.baseURL.appendingPathComponent("ws"), resolvingAgainstBaseURL: false)!
                    components.scheme = self.baseURL.scheme == "https" ? "wss" : "ws"
                    components.queryItems = [
                        URLQueryItem(name: Self.protocolQuery, value: String(Self.protocolVersion)),
                        URLQueryItem(name: "wsTicket", value: ticket),
                        URLQueryItem(name: "clientSurface", value: "desktop")
                    ]
                    guard let url = components.url else { throw AdapterError.invalidResponse }
                    let socket = try LocalWebSocketClient(url: url, session: self.client.session)
                    socket.connect()
                    var payload: [String: Any] = [:]
                    if let afterSequence { payload["afterSequence"] = afterSequence }
                    try await socket.sendJSON([
                        "_tag": "Request", "id": "1", "tag": "orchestration.subscribeShell", "payload": payload,
                        "headers": [], "traceId": Self.hex(16), "spanId": Self.hex(8), "sampled": false
                    ])
                    defer { socket.close() }
                    for try await text in socket.messages() {
                        try Task.checkCancellation()
                        guard let data = text.data(using: .utf8), let decoded = try? JSONSerialization.jsonObject(with: data) else { continue }
                        let frames = (decoded as? [[String: Any]]) ?? [(decoded as? [String: Any]) ?? [:]]
                        for frame in frames {
                            switch frame["_tag"] as? String {
                            case "Chunk":
                                for value in frame["values"] as? [[String: Any]] ?? [] { continuation.yield(value) }
                            case "Exit":
                                let exit = frame["exit"] as? [String: Any]
                                if exit?["_tag"] as? String == "Success" { continuation.finish() } else { continuation.finish(throwing: LocalHTTPError.streamClosed) }
                                return
                            case "Ping":
                                try await socket.sendJSON(["_tag": "Pong"])
                            case "Defect", "ClientProtocolError", "ClientEnd":
                                continuation.finish(throwing: LocalHTTPError.streamClosed)
                                return
                            default:
                                continue
                            }
                        }
                    }
                    continuation.finish(throwing: LocalHTTPError.streamClosed)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in pump.cancel() }
        }
    }

    private func webSocketTicket(_ token: String) async throws -> String {
        let object: Any
        do {
            object = try await client.json("POST", baseURL.appendingPathComponent("api/auth/websocket-ticket"), headers: headers(token),
                                           body: Data("{}".utf8), contentType: "application/json")
        } catch LocalHTTPError.status(let code) where code == 401 || code == 403 {
            throw AdapterError.unauthorized
        }
        guard let dictionary = object as? [String: Any], let ticket = dictionary["ticket"] as? String else { throw AdapterError.invalidResponse }
        return ticket
    }

    private static func hex(_ bytes: Int) -> String {
        (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}

/// T3 Code desktop / server. Thread shells carry a run status, a pending
/// runtime request (approval or question) and sequence numbers; the adapter
/// resumes from the last sequence and refetches the whole shell on a gap.
@MainActor
public final class T3CodeAdapter: IntegrationAdapter {
    nonisolated public static let bundleIdentifier = "com.t3tools.t3code"
    nonisolated public static let supportedContract = LocalT3Transport.protocolVersion
    nonisolated public static let pairingAccount = "t3code.pairing"
    nonisolated public static let accessTokenAccount = "t3code.access"

    public struct Configuration {
        public var baseURL: URL
        public var saltDirectory: URL
        public var secretStore: SecretStore
        public var transport: T3Transport?
        public var client: LocalHTTPClient
        public var isAppInstalled: @Sendable () -> Bool
        public var clock: AsyncClock
        public var backoff: BackoffPolicy
        public var random: @Sendable () -> Double

        public init(baseURL: URL = LocalT3Transport.defaultBaseURL,
                    saltDirectory: URL = CodexNotifyHook.applicationSupportDirectory,
                    secretStore: SecretStore = KeychainSecretStore(),
                    transport: T3Transport? = nil,
                    client: LocalHTTPClient = LocalHTTPClient(),
                    isAppInstalled: @escaping @Sendable () -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: T3CodeAdapter.bundleIdentifier) != nil },
                    clock: AsyncClock = SystemClock(),
                    backoff: BackoffPolicy = BackoffPolicy(),
                    random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) }) {
            self.baseURL = baseURL
            self.saltDirectory = saltDirectory
            self.secretStore = secretStore
            self.transport = transport
            self.client = client
            self.isAppInstalled = isAppInstalled
            self.clock = clock
            self.backoff = backoff
            self.random = random
        }
    }

    public let id = IntegrationID.t3code
    public private(set) var health: AdapterHealth = .notInstalled {
        didSet { if health != oldValue { onHealth?(health) } }
    }
    public var onEvent: ((CodexNotifyEvent) -> Void)?
    public var onSnapshot: (([CodexNotifyEvent]) -> Void)?
    public var onConnectionLost: (() -> Void)?
    public var onHealth: ((AdapterHealth) -> Void)?

    public private(set) var lastSequence: UInt64?
    public private(set) var snapshotCount = 0
    public private(set) var gapCount = 0

    private let configuration: Configuration
    private let supervisor: ConnectionSupervisor
    private var factory: HostEventFactory?
    private var instanceIdentity: String
    /// Hashed thread id → state and last run.
    private var threads: [String: TrackedRow] = [:]
    /// Hashed thread id + hashed run id for which a result already went out.
    private var settledRuns: Set<String> = []
    private var projectTitles: [String: String] = [:]

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
        instanceIdentity = configuration.baseURL.absoluteString
        supervisor = ConnectionSupervisor(clock: configuration.clock, policy: configuration.backoff, random: configuration.random)
        supervisor.onConnectionLost = { [weak self] in
            guard let self else { return }
            self.threads.removeAll()
            if self.health.isConnected { self.health = .connecting }
            self.onConnectionLost?()
        }
    }

    private func makeTransport() throws -> T3Transport {
        if let transport = configuration.transport { return transport }
        return try LocalT3Transport(baseURL: configuration.baseURL, client: configuration.client)
    }

    private var hasCredential: Bool {
        guard let token = try? configuration.secretStore.read(Self.accessTokenAccount) else { return false }
        return !token.isEmpty
    }

    public func probe() async -> AdapterHealth {
        if case .incompatible = health { return health }
        guard configuration.isAppInstalled() || hasCredential else {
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
        threads.removeAll()
        if case .incompatible = health {} else {
            health = configuration.isAppInstalled() || hasCredential ? .installed : .notInstalled
        }
        if wasConnected { onConnectionLost?() }
    }

    /// T3 Code hands out pairing links such as `http://127.0.0.1:3773/pair#token=…`
    /// ("Copy link") as well as the bare token ("Copy code only"). Accept either.
    nonisolated public static func pairingToken(from input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard trimmed.contains("://"), let components = URLComponents(string: trimmed) else { return trimmed }
        if let fragment = components.fragment {
            for pair in fragment.split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
                if parts.count == 2, parts[0] == "token", !parts[1].isEmpty { return parts[1].removingPercentEncoding ?? parts[1] }
            }
        }
        if let token = components.queryItems?.first(where: { $0.name == "token" })?.value, !token.isEmpty { return token }
        return nil
    }

    public func perform(_ action: SetupAction) async -> Result<Void, Error> {
        switch action {
        case .connect:
            start()
            return .success(())
        case .disconnect:
            stop()
            return .success(())
        case .pair(let code):
            guard let trimmed = Self.pairingToken(from: code) else { return .failure(AdapterError.unauthorized) }
            do {
                try configuration.secretStore.write(trimmed, account: Self.pairingAccount)
                let token = try await makeTransport().exchangePairing(code: trimmed)
                try configuration.secretStore.write(token, account: Self.accessTokenAccount)
            } catch let error as AdapterError {
                return .failure(error)
            } catch let error as SecretStoreError {
                return .failure(error)
            } catch {
                return .failure(AdapterError.unauthorized)
            }
            supervisor.stop()
            health = .installed
            start()
            return .success(())
        case .forget:
            supervisor.stop()
            threads.removeAll()
            do {
                try configuration.secretStore.delete(Self.pairingAccount)
                try configuration.secretStore.delete(Self.accessTokenAccount)
            } catch {
                return .failure(error)
            }
            health = configuration.isAppInstalled() ? .installed : .notInstalled
            return .success(())
        }
    }

    // MARK: Session

    private func ensureFactory() -> HostEventFactory? {
        if let factory { return factory }
        guard let made = try? HostEventFactory(integration: .t3code, saltDirectory: configuration.saltDirectory) else {
            health = .failed("identity salt is unavailable")
            return nil
        }
        factory = made
        return made
    }

    private func runSession(_ link: ConnectionLink) async throws {
        let transport = try makeTransport()
        let descriptor: [String: Any]
        do {
            descriptor = try await transport.descriptor()
        } catch {
            health = configuration.isAppInstalled() || hasCredential ? .installed : .notInstalled
            throw error
        }
        let version = (descriptor["orchestrationProtocolVersion"] as? NSNumber)?.intValue ?? 1
        guard version == Self.supportedContract else {
            health = .incompatible("T3 Code contract v\(version) is not supported")
            supervisor.stop()
            throw AdapterError.incompatibleContract
        }
        if let environment = descriptor["environmentId"] as? String, !environment.isEmpty { instanceIdentity = environment }
        guard let token = try? configuration.secretStore.read(Self.accessTokenAccount), !token.isEmpty else {
            health = .installed
            supervisor.stop()
            throw AdapterError.secretUnavailable
        }
        guard let factory = ensureFactory() else { throw AdapterError.secretUnavailable }
        health = .connecting

        let snapshot: [String: Any]
        do {
            snapshot = try await transport.shellSnapshot(accessToken: token)
        } catch AdapterError.unauthorized {
            health = .failed("T3 Code rejected the stored credential; pair again")
            supervisor.stop()
            throw AdapterError.unauthorized
        }
        let events = apply(snapshot: snapshot, factory: factory)
        link.markConnected()
        health = .connected(since: configuration.clock.now)
        snapshotCount += 1
        onSnapshot?(SnapshotReplayMarking.mark(events, firstConnect: link.isFirstConnect))

        for try await item in transport.shellStream(accessToken: token, afterSequence: lastSequence) {
            try Task.checkCancellation()
            try await handle(item, transport: transport, token: token, factory: factory)
        }
        throw LocalHTTPError.streamClosed
    }

    private func apply(snapshot: [String: Any], factory: HostEventFactory) -> [CodexNotifyEvent] {
        for project in snapshot["projects"] as? [[String: Any]] ?? [] {
            if let id = project["id"] as? String, let title = project["title"] as? String { projectTitles[id] = title }
        }
        if let sequence = (snapshot["snapshotSequence"] as? NSNumber)?.uint64Value {
            lastSequence = max(lastSequence ?? 0, sequence)
        }
        var events: [CodexNotifyEvent] = []
        var present: Set<String> = []
        for thread in snapshot["threads"] as? [[String: Any]] ?? [] {
            guard let id = thread["id"] as? String else { continue }
            present.insert(factory.hasher.session(id))
            if let event = transition(thread: thread, archived: false, factory: factory) { events.append(event) }
        }
        for thread in snapshot["archivedThreads"] as? [[String: Any]] ?? [] {
            guard let id = thread["id"] as? String else { continue }
            present.insert(factory.hasher.session(id))
            if let event = transition(thread: thread, archived: true, factory: factory) { events.append(event) }
        }
        for (key, row) in threads where !present.contains(key) {
            if row.state.isActive {
                events.append(factory.make(state: .ended, rawInstance: instanceIdentity, hashedSession: key, replayed: true))
            }
            threads.removeValue(forKey: key)
        }
        return events
    }

    /// `idle` → no row; `preparing`/`queued`/`starting`/`running` → running;
    /// `waiting` with a pending request → waiting_approval (or waiting_input for
    /// `user_input`), otherwise running; `completed`/`failed` as named;
    /// `interrupted`/`cancelled`/`rolled_back` → cancelled. Archived or deleted
    /// threads have no row.
    nonisolated static func state(for thread: [String: Any], archived: Bool) -> SessionState? {
        if archived { return nil }
        for field in ["archivedAt", "deletedAt"] {
            if let value = thread[field], !(value is NSNull) { return nil }
        }
        switch (thread["status"] as? String)?.lowercased() {
        case "preparing", "queued", "starting", "running": return .running
        case "waiting":
            guard let pending = thread["pendingRuntimeRequest"] as? [String: Any] else { return .running }
            return (pending["kind"] as? String) == "user_input" ? .waitingInput : .waitingApproval
        case "completed": return .completed
        case "failed": return .failed
        case "interrupted", "cancelled", "rolled_back": return .cancelled
        default: return nil
        }
    }

    private func transition(thread: [String: Any], archived: Bool, factory: HostEventFactory) -> CodexNotifyEvent? {
        guard let threadID = thread["id"] as? String, !threadID.isEmpty else { return nil }
        let key = factory.hasher.session(threadID)
        let previous = threads[key]
        let state = Self.state(for: thread, archived: archived)
        let runID = (thread["activeRunId"] as? String) ?? (thread["latestRunId"] as? String)
        let pending = thread["pendingRuntimeRequest"] as? [String: Any]
        let project = (thread["projectId"] as? String).flatMap { projectTitles[$0] }
        let engine = EngineMapping.integration(for: thread["providerInstanceId"] as? String)
        let startedAt = HostDate.parse(thread["activityRunStartedAt"]) ?? HostDate.parse(thread["latestRunStartedAt"])
        func make(_ state: SessionState, replayed: Bool = false) -> CodexNotifyEvent {
            factory.make(state: state, rawInstance: instanceIdentity, rawSession: threadID, engine: engine,
                         rawEngineSession: thread["activeProviderThreadId"] as? String, rawTurn: runID,
                         rawRequestID: state == .waitingApproval || state == .waitingInput ? pending?["id"] as? String : nil,
                         project: project, startedAt: startedAt, replayed: replayed)
        }
        guard let state else {
            threads.removeValue(forKey: key)
            if let previous, previous.state.isActive { return make(.ended, replayed: true) }
            return nil
        }
        if state.isTerminal {
            threads.removeValue(forKey: key)
            let settledKey = key + "/" + (runID.map(factory.hasher.turn) ?? "")
            guard !settledRuns.contains(settledKey) else { return nil }
            if settledRuns.count > 4096 { settledRuns.removeAll() }
            settledRuns.insert(settledKey)
            return make(state)
        }
        let hashedTurn = runID.map(factory.hasher.turn)
        let hashedRequest = (pending?["id"] as? String).map(factory.hasher.request)
        let row = TrackedRow(state: state, turn: hashedTurn ?? hashedRequest)
        if previous == row, state != .waitingApproval { return nil }
        threads[key] = row
        return make(state)
    }

    private func handle(_ item: [String: Any], transport: T3Transport, token: String, factory: HostEventFactory) async throws {
        let kind = item["kind"] as? String
        if kind == "snapshot" {
            guard let snapshot = item["snapshot"] as? [String: Any] else { return }
            snapshotCount += 1
            onSnapshot?(SnapshotReplayMarking.mark(apply(snapshot: snapshot, factory: factory), firstConnect: false))
            return
        }
        guard let sequence = (item["sequence"] as? NSNumber)?.uint64Value else { return }
        if let last = lastSequence, sequence > last + 1 {
            gapCount += 1
            let snapshot = try await transport.shellSnapshot(accessToken: token)
            snapshotCount += 1
            let events = apply(snapshot: snapshot, factory: factory)
            lastSequence = max(lastSequence ?? 0, sequence)
            onSnapshot?(SnapshotReplayMarking.mark(events, firstConnect: false))
            return
        }
        if let last = lastSequence, sequence <= last { return }
        lastSequence = sequence
        switch kind {
        case "thread.updated":
            guard let thread = item["thread"] as? [String: Any] else { return }
            let archived = (item["location"] as? String) == "archive"
            if let event = transition(thread: thread, archived: archived, factory: factory) { onEvent?(event) }
        case "thread.removed":
            guard let threadID = item["threadId"] as? String else { return }
            let key = factory.hasher.session(threadID)
            if let row = threads.removeValue(forKey: key), row.state.isActive {
                onEvent?(factory.make(state: .ended, rawInstance: instanceIdentity, hashedSession: key, replayed: true))
            }
        case "project.updated":
            if let project = item["project"] as? [String: Any], let id = project["id"] as? String, let title = project["title"] as? String {
                projectTitles[id] = title
            }
        case "project.removed":
            if let id = item["projectId"] as? String { projectTitles.removeValue(forKey: id) }
        default:
            return
        }
    }
}
