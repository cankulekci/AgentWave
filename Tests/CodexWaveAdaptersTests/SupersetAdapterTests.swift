import CodexWaveCore
import CodexWaveTestSupport
import XCTest
@testable import CodexWaveAdapters

/// Scripted Superset host-service.
final class FakeSupersetTransport: SupersetTransport, @unchecked Sendable {
    private let lock = NSLock()
    var bindings: [[String: Any]] = []
    var chatSessions: [[String: Any]]? = []
    private(set) var terminalListCalls = 0
    private(set) var chatStreams: [String] = []
    private var eventContinuation: AsyncThrowingStream<[String: Any], Error>.Continuation?
    private var chatContinuations: [String: AsyncThrowingStream<[String: Any], Error>.Continuation] = [:]

    func listTerminalAgents() async throws -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        terminalListCalls += 1
        return bindings
    }

    func listChatSessions() async throws -> [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        guard let chatSessions else { throw AdapterError.invalidResponse }
        return chatSessions
    }

    func eventStream() -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { continuation in
            lock.lock(); eventContinuation = continuation; lock.unlock()
        }
    }

    func chatStream(sessionID: String) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { continuation in
            lock.lock(); chatStreams.append(sessionID); chatContinuations[sessionID] = continuation; lock.unlock()
        }
    }

    var eventStreamOpen: Bool { lock.lock(); defer { lock.unlock() }; return eventContinuation != nil }
    func push(_ message: [String: Any]) { lock.lock(); let c = eventContinuation; lock.unlock(); c?.yield(message) }
    func dropEvents() { lock.lock(); let c = eventContinuation; eventContinuation = nil; lock.unlock(); c?.finish(throwing: LocalHTTPError.streamClosed) }
    func pushChat(_ sessionID: String, _ envelope: [String: Any]) { lock.lock(); let c = chatContinuations[sessionID]; lock.unlock(); c?.yield(envelope) }
    func hasChatStream(_ sessionID: String) -> Bool { lock.lock(); defer { lock.unlock() }; return chatContinuations[sessionID] != nil }
}

@MainActor
final class SupersetAdapterTests: XCTestCase {
    private var salt: TemporarySalt!
    private var home: URL!
    private let token = "sekrit-superset-token-9f8e7d"
    private var transport: FakeSupersetTransport!
    private var secrets: InMemorySecretStore!
    private var manifestsSeen: [SupersetManifest] = []

    override func setUpWithError() throws {
        salt = try TemporarySalt()
        home = salt.directory.appendingPathComponent("superset-home")
        transport = FakeSupersetTransport()
        secrets = InMemorySecretStore()
        try writeManifest(endpoint: "http://127.0.0.1:61235")
    }

    private func writeManifest(endpoint: String) throws {
        let directory = home.appendingPathComponent("host/org_123")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let manifest: [String: Any] = ["pid": 4321, "endpoint": endpoint, "authToken": token, "startedAt": 1_700_000_000_000, "organizationId": "org_123"]
        try JSONSerialization.data(withJSONObject: manifest).write(to: directory.appendingPathComponent("manifest.json"))
    }

    private func makeAdapter() -> SupersetAdapter {
        let transport = self.transport!
        let seen = Seen()
        let adapter = SupersetAdapter(configuration: .init(
            homeDirectory: home, saltDirectory: salt.directory, secretStore: secrets,
            transportFactory: { manifest in seen.append(manifest); return transport },
            isProcessAlive: { _ in true }, clock: TestClock(), chatPollInterval: 0.05))
        seenBox = seen
        return adapter
    }
    private var seenBox: Seen?

    private func binding(_ terminalID: String, agent: String, event: String, sessionID: String? = "agent-sess-1") -> [String: Any] {
        var row: [String: Any] = ["terminalId": terminalID, "workspaceId": "ws-1", "agentId": agent, "startedAt": 1_700_000_000_000,
                                  "lastEventAt": 1_700_000_050_000, "lastEventType": event]
        if let sessionID { row["agentSessionId"] = sessionID }
        return row
    }

    private func lifecycle(_ terminalID: String, _ eventType: String, agent: String = "claude") -> [String: Any] {
        ["type": "agent:lifecycle", "workspaceId": "ws-1", "eventType": eventType, "terminalId": terminalID,
         "agent": ["agentId": agent, "sessionId": "agent-sess-1"], "occurredAt": 1_700_000_060_000]
    }

    func testTerminalStopEndsAndPermissionRequestOnlyMeansRunning() async throws {
        transport.bindings = [binding("term-A", agent: "claude", event: "Start"), binding("term-B", agent: "codex", event: "Attached"),
                              binding("term-C", agent: "claude", event: "Stop")]
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        await assertProbe(adapter, .installed)
        adapter.start()
        defer { adapter.stop() }
        try await eventually { sink.snapshots.count == 1 && self.transport.eventStreamOpen }

        let snapshot = sink.snapshots[0]
        XCTAssertEqual(snapshot.count, 1, "Attached is idle and an old Stop is history")
        XCTAssertEqual(snapshot[0].state, .running)
        XCTAssertEqual(snapshot[0].engine, .claude)
        XCTAssertEqual(snapshot[0].session, salt.hasher.session("term-A"))
        XCTAssertEqual(snapshot[0].engineSession, salt.hasher.engineSession("agent-sess-1"))
        XCTAssertEqual(snapshot[0].instance, salt.hasher.instance("org_123:4321:1700000000000.0"))

        transport.push(lifecycle("term-A", "PermissionRequest"))
        transport.push(lifecycle("term-B", "PermissionRequest", agent: "codex"))
        try await eventually { sink.events.count == 1 }
        XCTAssertEqual(sink.events[0].state, .running, "Superset maps PreToolUse to PermissionRequest, so it is not an approval")
        XCTAssertEqual(sink.events[0].session, salt.hasher.session("term-B"))
        XCTAssertEqual(sink.events[0].engine, .codex)

        transport.push(lifecycle("term-A", "Stop"))
        try await eventually { sink.events.count == 2 }
        XCTAssertEqual(sink.events[1].state, .ended)
        XCTAssertEqual(sink.events[1].session, salt.hasher.session("term-A"))
        XCTAssertFalse(sink.events[1].replayed)

        transport.push(lifecycle("term-B", "Failed", agent: "codex"))
        try await eventually { sink.events.count == 3 }
        XCTAssertEqual(sink.events[2].state, .failed)

        transport.push(["type": "terminal:lifecycle", "workspaceId": "ws-1", "terminalId": "term-Z", "eventType": "exit", "exitCode": 0, "signal": 0, "occurredAt": 1])
        transport.push(lifecycle("term-Q", "Stop"))
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(sink.events.count, 3, "stops for terminals we never saw running are not news")
    }

    func testTokenLivesInTheSecretStoreAndNowhereElse() async throws {
        transport.bindings = [binding("term-A", agent: "claude", event: "Start")]
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        defer { adapter.stop() }
        try await eventually { sink.snapshots.count == 1 && self.transport.eventStreamOpen }

        XCTAssertEqual(try secrets.read(SupersetAdapter.tokenAccount), token)
        XCTAssertEqual(seenBox?.manifests.first?.authToken, token)
        assertNoLeak(sink.all, of: [token, "ws-1", "term-A", "agent-sess-1"])
        for health in sink.healths {
            XCTAssertFalse(String(describing: health).contains(token))
        }
        for error in [AdapterError.unauthorized, .remoteEndpoint, .invalidResponse, .secretUnavailable] {
            XCTAssertFalse(error.localizedDescription.contains(token))
        }
        XCTAssertFalse(SecretStoreError.keychain(-25300).localizedDescription.contains("25300"))

        transport.dropEvents()
        try await eventually { sink.losses == 1 }
        try await eventually { sink.snapshots.count == 2 }
        XCTAssertEqual(secrets.writeCounts[SupersetAdapter.tokenAccount], 1, "an unchanged token is not rewritten")
    }

    func testRemoteManifestEndpointIsRefused() async throws {
        try writeManifest(endpoint: "http://192.168.7.7:4000")
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        await assertProbe(adapter, .incompatible("remote endpoints are not allowed"))
        adapter.start()
        try await eventually { adapter.health == .incompatible("remote endpoints are not allowed") }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertTrue(seenBox?.manifests.isEmpty ?? true, "no transport is built for a remote endpoint")
        XCTAssertTrue(sink.all.isEmpty)
        XCTAssertNil(try secrets.read(SupersetAdapter.tokenAccount))
    }

    func testChatTurnResultsAreReported() async throws {
        transport.chatSessions = [["id": "chat-1", "state": ["status": "running", "harness": "claude-code", "harnessSessionId": "h-1", "title": "Fix tests"]]]
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        defer { adapter.stop() }
        try await eventually { sink.snapshots.count == 1 && self.transport.hasChatStream("chat-1") }
        XCTAssertEqual(sink.snapshots[0].map(\.state), [.running])
        XCTAssertEqual(sink.snapshots[0][0].engine, .claude)
        XCTAssertEqual(sink.snapshots[0][0].engineSession, salt.hasher.engineSession("h-1"))
        XCTAssertEqual(sink.snapshots[0][0].project, "Fix tests")

        transport.pushChat("chat-1", ["v": 1, "sessionId": "chat-1", "ts": 1, "cursor": ["seq": 9], "event": ["type": "turn", "turn": ["id": "turn-1", "status": "running", "startedAtMs": 1]]])
        transport.pushChat("chat-1", ["v": 1, "sessionId": "chat-1", "ts": 2, "cursor": ["seq": 10], "event": ["type": "turn", "turn": ["id": "turn-1", "status": "completed", "startedAtMs": 1, "completedAtMs": 2]]])
        try await eventually { sink.events.contains { $0.state == .completed } }
        let completed = sink.events.first { $0.state == .completed }!
        XCTAssertEqual(completed.turn, salt.hasher.turn("turn-1"))
        XCTAssertEqual(completed.session, salt.hasher.session("chat:chat-1"))
        XCTAssertFalse(completed.replayed)

        transport.pushChat("chat-1", ["v": 1, "sessionId": "chat-1", "ts": 3, "cursor": ["seq": 11], "event": ["type": "turn", "turn": ["id": "turn-2", "status": "interrupted", "startedAtMs": 3]]])
        try await eventually { sink.events.contains { $0.state == .cancelled } }
        transport.pushChat("chat-1", ["v": 1, "sessionId": "chat-1", "ts": 4, "cursor": ["seq": 12], "event": ["type": "turn", "turn": ["id": "turn-3", "status": "failed", "startedAtMs": 4]]])
        try await eventually { sink.events.contains { $0.state == .failed } }
        XCTAssertEqual(SupersetAdapter.chatState(forStatus: "awaiting_input"), .waitingInput)
        XCTAssertNil(SupersetAdapter.chatState(forStatus: "dead"))
    }

    func testTRPCUnwrapping() {
        XCTAssertEqual(LocalSupersetTransport.unwrapTRPC(["result": ["data": ["json": [1, 2]]]]) as? [Int], [1, 2])
        XCTAssertEqual(LocalSupersetTransport.unwrapTRPC(["result": ["data": [3]]]) as? [Int], [3])
        XCTAssertNil(LocalSupersetTransport.unwrapTRPC(["error": ["message": "nope"]]))
    }

    func testManifestParsingAndDiscovery() throws {
        let manifests = SupersetDiscovery.manifests(home: home)
        XCTAssertEqual(manifests.count, 1)
        XCTAssertEqual(manifests[0].endpoint, URL(string: "http://127.0.0.1:61235"))
        XCTAssertNil(SupersetDiscovery.live(home: home, isAlive: { _ in false }))
        XCTAssertNotNil(SupersetDiscovery.live(home: home, isAlive: { $0 == 4321 }))
        XCTAssertNil(SupersetManifest.parse(Data(#"{"pid": 1, "endpoint": "http://127.0.0.1:1"}"#.utf8)))
    }
}

private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var manifests: [SupersetManifest] = []
    func append(_ manifest: SupersetManifest) { lock.lock(); manifests.append(manifest); lock.unlock() }
}
