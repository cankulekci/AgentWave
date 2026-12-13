import CodexWaveCore
import CodexWaveTestSupport
import XCTest
@testable import CodexWaveAdapters

/// Scripted T3 Code environment.
final class FakeT3Transport: T3Transport, @unchecked Sendable {
    private let lock = NSLock()
    var descriptorObject: [String: Any] = ["environmentId": "env-1", "label": "Mac", "platform": "darwin", "serverVersion": "0.1.0",
                                            "orchestrationProtocolVersion": 2, "capabilities": [:]]
    var snapshot: [String: Any] = ["schemaVersion": 1, "snapshotSequence": 10, "threads": [], "archivedThreads": [], "projects": []]
    var accessToken = "t3-access-token-ab12cd"
    private(set) var exchangedCodes: [String] = []
    private(set) var snapshotCalls = 0
    private(set) var snapshotTokens: [String] = []
    private(set) var streamAfter: [UInt64?] = []
    private var continuation: AsyncThrowingStream<[String: Any], Error>.Continuation?

    func descriptor() async throws -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        return descriptorObject
    }

    func exchangePairing(code: String) async throws -> String {
        lock.lock(); defer { lock.unlock() }
        exchangedCodes.append(code)
        return accessToken
    }

    func shellSnapshot(accessToken: String) async throws -> [String: Any] {
        lock.lock(); defer { lock.unlock() }
        guard accessToken == self.accessToken else { throw AdapterError.unauthorized }
        snapshotCalls += 1
        snapshotTokens.append(accessToken)
        return snapshot
    }

    func shellStream(accessToken: String, afterSequence: UInt64?) -> AsyncThrowingStream<[String: Any], Error> {
        AsyncThrowingStream { continuation in
            lock.lock(); streamAfter.append(afterSequence); self.continuation = continuation; lock.unlock()
        }
    }

    var streamOpen: Bool { lock.lock(); defer { lock.unlock() }; return continuation != nil }
    func push(_ item: [String: Any]) { lock.lock(); let c = continuation; lock.unlock(); c?.yield(item) }
    func drop() { lock.lock(); let c = continuation; continuation = nil; lock.unlock(); c?.finish(throwing: LocalHTTPError.streamClosed) }
    func setSnapshot(_ snapshot: [String: Any]) { lock.lock(); self.snapshot = snapshot; lock.unlock() }
}

@MainActor
final class T3CodeAdapterTests: XCTestCase {
    private var salt: TemporarySalt!
    private var transport: FakeT3Transport!
    private var secrets: InMemorySecretStore!

    override func setUpWithError() throws {
        salt = try TemporarySalt()
        transport = FakeT3Transport()
        secrets = InMemorySecretStore()
    }

    private func makeAdapter() -> T3CodeAdapter {
        T3CodeAdapter(configuration: .init(saltDirectory: salt.directory, secretStore: secrets, transport: transport,
                                           isAppInstalled: { true }, clock: TestClock(), backoff: BackoffPolicy(initial: 0.01, maximum: 0.01)))
    }

    private func thread(_ id: String, status: String, run: String? = "run-1", pending: [String: Any]? = nil,
                        provider: String = "codex", project: String = "proj-1", archivedAt: Any = NSNull()) -> [String: Any] {
        [
            "id": id, "projectId": project, "title": "Investigate flaky login test", "providerInstanceId": provider,
            "modelSelection": ["model": "gpt-5"], "runtimeMode": "full-access", "interactionMode": "default",
            "branch": "t3/\(id)", "worktreePath": "/Users/someone/private/worktrees/\(id)",
            "lineage": ["relationshipToParent": "root"], "forkedFrom": NSNull(),
            "activeProviderThreadId": "provider-thread-\(id)", "latestRunId": run as Any, "activeRunId": status == "idle" ? NSNull() : run as Any,
            "activityRunStartedAt": "2026-10-05T09:30:00.000Z", "status": status, "pendingRuntimeRequest": pending as Any,
            "latestVisibleMessage": ["id": "m1", "role": "assistant", "text": "I changed the file", "updatedAt": "2026-10-05T09:31:00Z"],
            "latestUserMessageAt": NSNull(), "hasActionableProposedPlan": false, "itemCount": 3, "visibleItemCount": 3,
            "createdAt": "2026-10-05T09:00:00Z", "updatedAt": "2026-10-05T09:31:00Z", "archivedAt": archivedAt,
            "settledOverride": NSNull(), "settledAt": NSNull(), "deletedAt": NSNull()
        ]
    }

    private func snapshot(sequence: Int, threads: [[String: Any]], archived: [[String: Any]] = []) -> [String: Any] {
        ["schemaVersion": 1, "snapshotSequence": sequence, "threads": threads, "archivedThreads": archived,
         "projects": [["id": "proj-1", "title": "codexwave", "workspaceRoot": "/Users/someone/private/codexwave", "scripts": [], "createdAt": "2026-01-01T00:00:00Z"]]]
    }

    func testContractMismatchRefusesToSubscribe() async throws {
        transport.descriptorObject["orchestrationProtocolVersion"] = 3
        try secrets.write(transport.accessToken, account: T3CodeAdapter.accessTokenAccount)
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        try await eventually { adapter.health == .incompatible("T3 Code contract v3 is not supported") }
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertEqual(transport.snapshotCalls, 0)
        XCTAssertTrue(sink.all.isEmpty)
        XCTAssertEqual(adapter.health, .incompatible("T3 Code contract v3 is not supported"), "no retry loop keeps running")
        await assertProbe(adapter, .incompatible("T3 Code contract v3 is not supported"))

        transport.descriptorObject.removeValue(forKey: "orchestrationProtocolVersion")
        let legacy = makeAdapter()
        legacy.start()
        try await eventually { legacy.health == .incompatible("T3 Code contract v1 is not supported") }
    }

    func testPairingStoresSecretsAndConnects() async throws {
        transport.setSnapshot(snapshot(sequence: 5, threads: [thread("th-1", status: "running")]))
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        try await eventually { adapter.health == .installed && !self.transport.streamOpen }
        XCTAssertEqual(transport.snapshotCalls, 0, "nothing is fetched without a credential")

        let result = await adapter.perform(.pair(code: "  PAIR-CODE-7788  "))
        if case .failure(let error) = result { XCTFail("pairing failed: \(error)") }
        XCTAssertEqual(transport.exchangedCodes, ["PAIR-CODE-7788"])
        XCTAssertEqual(try secrets.read(T3CodeAdapter.pairingAccount), "PAIR-CODE-7788")
        XCTAssertEqual(try secrets.read(T3CodeAdapter.accessTokenAccount), transport.accessToken)
        try await eventually { sink.snapshots.count == 1 && self.transport.streamOpen }
        XCTAssertEqual(transport.snapshotTokens, [transport.accessToken])
        XCTAssertEqual(sink.snapshots[0].map(\.state), [.running])
        XCTAssertEqual(sink.snapshots[0][0].engine, .codex)
        XCTAssertEqual(sink.snapshots[0][0].project, "codexwave")
        XCTAssertEqual(sink.snapshots[0][0].engineSession, salt.hasher.engineSession("provider-thread-th-1"))
        XCTAssertEqual(sink.snapshots[0][0].turn, salt.hasher.turn("run-1"))
        XCTAssertEqual(sink.snapshots[0][0].instance, salt.hasher.instance("env-1"))
        XCTAssertEqual(transport.streamAfter, [5])
        assertNoLeak(sink.all, of: ["/Users", "private", "PAIR-CODE", transport.accessToken, "provider-thread", "th-1", "flaky"])

        _ = await adapter.perform(.forget)
        XCTAssertNil(try secrets.read(T3CodeAdapter.pairingAccount))
        XCTAssertNil(try secrets.read(T3CodeAdapter.accessTokenAccount))
        XCTAssertEqual(adapter.health, .installed)
    }

    func testSequenceGapForcesSnapshotAndApprovalsAreRequests() async throws {
        try secrets.write(transport.accessToken, account: T3CodeAdapter.accessTokenAccount)
        transport.setSnapshot(snapshot(sequence: 10, threads: [thread("th-1", status: "running")]))
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        defer { adapter.stop() }
        try await eventually { sink.snapshots.count == 1 && self.transport.streamOpen }
        XCTAssertEqual(adapter.lastSequence, 10)

        let pending: [String: Any] = ["id": "req-55", "kind": "command_approval", "createdAt": "2026-10-05T09:32:00Z"]
        transport.push(["kind": "thread.updated", "sequence": 11, "location": "active", "thread": thread("th-1", status: "waiting", pending: pending)])
        try await eventually { sink.events.count == 1 }
        XCTAssertEqual(sink.events[0].state, .waitingApproval)
        XCTAssertEqual(sink.events[0].requestID, salt.hasher.request("req-55"))
        XCTAssertEqual(adapter.lastSequence, 11)

        transport.push(["kind": "thread.updated", "sequence": 12, "location": "active", "thread": thread("th-1", status: "completed")])
        try await eventually { sink.events.count == 2 }
        XCTAssertEqual(sink.events[1].state, .completed)
        XCTAssertFalse(sink.events[1].replayed)

        // Sequence 13 and 14 never arrive: refetch instead of guessing.
        transport.setSnapshot(snapshot(sequence: 15, threads: [thread("th-1", status: "completed"), thread("th-2", status: "running", run: "run-9")]))
        transport.push(["kind": "thread.updated", "sequence": 15, "location": "active", "thread": thread("th-2", status: "running", run: "run-9")])
        try await eventually { adapter.gapCount == 1 && sink.snapshots.count == 2 }
        XCTAssertEqual(transport.snapshotCalls, 2)
        XCTAssertEqual(adapter.lastSequence, 15)
        XCTAssertEqual(sink.snapshots[1].map(\.state), [.running], "the completed run was already reported")
        XCTAssertEqual(sink.snapshots[1][0].session, salt.hasher.session("th-2"))

        transport.push(["kind": "thread.updated", "sequence": 14, "location": "active", "thread": thread("th-2", status: "failed", run: "run-9")])
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(sink.events.count, 2, "stale sequences are ignored")

        transport.push(["kind": "thread.updated", "sequence": 16, "location": "active", "thread": thread("th-2", status: "waiting", run: "run-9", pending: ["id": "q-1", "kind": "user_input", "createdAt": "2026-10-05T09:40:00Z"])])
        try await eventually { sink.events.count == 3 }
        XCTAssertEqual(sink.events[2].state, .waitingInput)

        transport.push(["kind": "thread.removed", "sequence": 17, "location": "active", "threadId": "th-2"])
        try await eventually { sink.events.count == 4 }
        XCTAssertEqual(sink.events[3].state, .ended)
        XCTAssertTrue(sink.events[3].replayed, "a removed thread leaves without claiming a result")

        // Reconnect resumes from the last sequence.
        transport.drop()
        try await eventually { sink.losses == 1 && self.transport.streamAfter.count == 2 }
        XCTAssertEqual(transport.streamAfter[1], 17)
    }

    func testInvalidCredentialStopsWithAStaticMessage() async throws {
        try secrets.write("stale-token", account: T3CodeAdapter.accessTokenAccount)
        let adapter = makeAdapter()
        adapter.start()
        try await eventually { adapter.health == .failed("T3 Code rejected the stored credential; pair again") }
        XCTAssertFalse(String(describing: adapter.health).contains("stale-token"))
    }

    func testThreadStateMapping() {
        XCTAssertEqual(T3CodeAdapter.state(for: thread("a", status: "running"), archived: false), .running)
        XCTAssertEqual(T3CodeAdapter.state(for: thread("a", status: "queued"), archived: false), .running)
        XCTAssertEqual(T3CodeAdapter.state(for: thread("a", status: "waiting"), archived: false), .running, "waiting without a request is background work")
        XCTAssertEqual(T3CodeAdapter.state(for: thread("a", status: "waiting", pending: ["id": "r", "kind": "file_change_approval"]), archived: false), .waitingApproval)
        XCTAssertEqual(T3CodeAdapter.state(for: thread("a", status: "waiting", pending: ["id": "r", "kind": "user_input"]), archived: false), .waitingInput)
        XCTAssertEqual(T3CodeAdapter.state(for: thread("a", status: "interrupted"), archived: false), .cancelled)
        XCTAssertEqual(T3CodeAdapter.state(for: thread("a", status: "rolled_back"), archived: false), .cancelled)
        XCTAssertEqual(T3CodeAdapter.state(for: thread("a", status: "failed"), archived: false), .failed)
        XCTAssertNil(T3CodeAdapter.state(for: thread("a", status: "idle"), archived: false))
        XCTAssertNil(T3CodeAdapter.state(for: thread("a", status: "running"), archived: true))
        XCTAssertNil(T3CodeAdapter.state(for: thread("a", status: "running", archivedAt: "2026-10-05T10:00:00Z"), archived: false))
    }

    func testPairingAcceptsLinkOrBareToken() {
        XCTAssertEqual(T3CodeAdapter.pairingToken(from: "  abc123  "), "abc123")
        XCTAssertEqual(T3CodeAdapter.pairingToken(from: "http://127.0.0.1:3773/pair#token=tok%2Ben"), "tok+en")
        XCTAssertEqual(T3CodeAdapter.pairingToken(from: "http://127.0.0.1:3773/pair?token=q-token"), "q-token")
        XCTAssertNil(T3CodeAdapter.pairingToken(from: "http://127.0.0.1:3773/pair"), "a link without a token is rejected, not sent as a token")
        XCTAssertNil(T3CodeAdapter.pairingToken(from: "   "))
    }
}
