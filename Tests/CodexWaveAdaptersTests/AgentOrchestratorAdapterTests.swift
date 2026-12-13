import CodexWaveCore
import CodexWaveTestSupport
import XCTest
@testable import CodexWaveAdapters

@MainActor
final class AgentOrchestratorAdapterTests: XCTestCase {
    private var salt: TemporarySalt!
    private var server: LocalTestServer!
    private var channels = Channels()
    private let sessions = SessionsBox()

    override func setUpWithError() throws {
        salt = try TemporarySalt()
        server = try LocalTestServer()
        channels = Channels()
        let channels = self.channels
        let sessions = self.sessions
        server.handler = { request in
            if request.pathOnly == "/api/v1/events" {
                let channel = LocalTestServer.SSEChannel()
                channels.append(channel)
                return .sse(channel)
            }
            if request.pathOnly == "/api/v1/sessions" {
                return .json(["sessions": sessions.rows])
            }
            if request.pathOnly == "/api/v1/projects" {
                return .json(["projects": [["id": "timing", "name": "timing", "path": "/Users/someone/private/timing", "kind": "single_repo"]]])
            }
            if request.pathOnly.hasPrefix("/api/v1/sessions/") {
                let id = String(request.pathOnly.dropFirst("/api/v1/sessions/".count))
                if let session = sessions.rows.first(where: { ($0["id"] as? String) == id }) { return .json(["session": session]) }
                return .status(404)
            }
            return .status(404)
        }
    }

    override func tearDown() {
        server.stop()
    }

    private func session(_ id: String, activity: String, status: String, terminated: Bool = false, harness: String = "claude-code") -> [String: Any] {
        [
            "id": id, "projectId": "proj-1", "kind": "task", "harness": harness, "mode": "tui",
            "activity": ["state": activity, "lastActivityAt": "2026-10-05T10:00:00Z"],
            "isTerminated": terminated, "status": status, "scmStatus": status == "working" ? "" : status,
            "kanbanColumn": "building", "displayStatus": "Working", "statusReadiness": "ready",
            "workspacePath": "/Users/someone/private/workspaces/\(id)-repo", "branch": "ao/\(id)",
            "createdAt": "2026-10-05T09:00:00Z", "updatedAt": "2026-10-05T10:00:00Z", "prs": [],
            "agentSessionId": "agent-session-\(id)"
        ]
    }

    private func setSessions(_ rows: [[String: Any]]) {
        sessions.rows = rows
    }

    private func makeAdapter() -> AgentOrchestratorAdapter {
        AgentOrchestratorAdapter(configuration: .init(
            stateDirectory: salt.directory, baseURL: server.baseURL, saltDirectory: salt.directory,
            clock: TestClock(), backoff: BackoffPolicy(initial: 0.01, maximum: 0.01)))
    }

    func testSnapshotMapsActivityAndIgnoresPullRequestStatuses() async throws {
        setSessions([
            session("s1", activity: "active", status: "working"),
            session("s2", activity: "waiting_input", status: "needs_input"),
            session("s3", activity: "blocked", status: "needs_input"),
            session("s4", activity: "active", status: "pr_open"),
            session("s5", activity: "idle", status: "merged"),
            session("s6", activity: "exited", status: "exited"),
            session("s7", activity: "active", status: "working", terminated: true)
        ])
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        await assertProbe(adapter, .installed)
        adapter.start()
        try await eventually { sink.snapshots.count == 1 }
        defer { adapter.stop() }

        let byID = Dictionary(uniqueKeysWithValues: sink.snapshots[0].map { ($0.session!, $0) })
        func state(_ id: String) -> SessionState? { byID[salt.hasher.session(id)]?.state }
        XCTAssertEqual(state("s1"), .running)
        XCTAssertEqual(state("s2"), .waitingInput, "needs_input is a question, not an approval")
        XCTAssertEqual(state("s3"), .waitingApproval, "blocked is a permission dialog")
        XCTAssertEqual(state("s4"), .running, "PR status is ignored; the agent is active")
        XCTAssertNil(state("s5"), "idle with a merged PR has no row")
        XCTAssertNil(state("s6"), "an exit before we connected is history")
        XCTAssertNil(state("s7"), "a termination before we connected is history")
        let running = byID[salt.hasher.session("s1")]!
        XCTAssertEqual(running.engine, .claude)
        XCTAssertEqual(running.project, "s1-repo")
        XCTAssertEqual(running.engineSession, salt.hasher.engineSession("agent-session-s1"))
        XCTAssertEqual(running.instance, salt.hasher.instance(server.baseURL.absoluteString))
        assertNoLeak(sink.snapshots[0], of: ["/Users", "private", "agent-session", "proj-1"])
        XCTAssertTrue(adapter.health.isConnected)
    }

    func testStreamResumesWithCursorToleratesHeartbeatsAndIgnoresPREvents() async throws {
        setSessions([session("s1", activity: "active", status: "working")])
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        defer { adapter.stop() }
        try await eventually { self.channels.count == 1 && self.channels[0].isOpen }
        let first = channels[0]
        XCTAssertEqual(first.request?.query["after"], AgentOrchestratorAdapter.headCursor, "0.13.3 rejects `latest`; a cursor beyond the head starts at the head")
        XCTAssertNil(first.request?.headers["last-event-id"])

        first.push(id: "41", event: "cursor", data: "{}")
        try await eventually { adapter.lastSequence == 41 }
        first.push(event: "heartbeat", data: "{}")
        first.comment("ping")
        first.push(id: "42", event: "pr_updated", data: json(["seq": 42, "projectId": "proj-1", "sessionId": "s1", "type": "pr_updated", "payload": ["number": 7, "state": "open"]]))
        try await eventually { adapter.lastSequence == 42 }
        XCTAssertTrue(sink.events.isEmpty)
        XCTAssertEqual(adapter.ignoredEventCount, 1)

        first.push(id: "43", event: "session_updated", data: json(["seq": 43, "projectId": "proj-1", "sessionId": "s1", "type": "session_updated",
                                                                  "payload": ["id": "s1", "activity": "waiting_input", "isTerminated": false]]))
        try await eventually { sink.events.count == 1 }
        XCTAssertEqual(sink.events[0].state, .waitingInput)
        XCTAssertEqual(sink.events[0].session, salt.hasher.session("s1"))

        // The daemon goes away: rows become unknown, then we resume from the cursor.
        first.drop()
        try await eventually { sink.losses == 1 }
        try await eventually { self.channels.count == 2 && self.channels[1].isOpen }
        XCTAssertEqual(channels[1].request?.query["after"], "43")
        XCTAssertEqual(channels[1].request?.headers["last-event-id"], "43")
        XCTAssertEqual(adapter.snapshotCount, 2)
        XCTAssertEqual(sink.snapshots.count, 2)
        XCTAssertEqual(sink.snapshots[1].map(\.state), [.running])
        XCTAssertFalse(sink.snapshots[1][0].replayed)
    }

    func testSequenceGapForcesFullSnapshotAndNewSessionsAreFetched() async throws {
        setSessions([session("s1", activity: "active", status: "working")])
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        defer { adapter.stop() }
        try await eventually { self.channels.count == 1 && self.channels[0].isOpen }
        let channel = channels[0]
        channel.push(id: "10", event: "cursor", data: "{}")
        try await eventually { adapter.lastSequence == 10 }

        setSessions([session("s1", activity: "active", status: "working"), session("s2", activity: "blocked", status: "needs_input")])
        channel.push(id: "11", event: "session_created", data: json(["seq": 11, "projectId": "proj-1", "sessionId": "s2", "type": "session_created",
                                                                   "payload": ["id": "s2", "activity": "blocked", "isTerminated": false]]))
        try await eventually { sink.events.count == 1 }
        XCTAssertEqual(sink.events[0].state, .waitingApproval)
        XCTAssertEqual(sink.events[0].engine, .claude, "metadata of an unknown session is fetched once")

        setSessions([session("s2", activity: "blocked", status: "needs_input")])
        channel.push(id: "20", event: "session_updated", data: json(["seq": 20, "sessionId": "s1", "type": "session_updated",
                                                                   "payload": ["id": "s1", "activity": "exited", "isTerminated": false]]))
        try await eventually { adapter.snapshotCount == 2 }
        XCTAssertEqual(adapter.lastSequence, 20)
        XCTAssertEqual(sink.snapshots.count, 2)
        let gapSnapshot = sink.snapshots[1]
        XCTAssertEqual(gapSnapshot.count, 2)
        XCTAssertEqual(gapSnapshot.first { $0.session == salt.hasher.session("s1") }?.state, .ended, "a session that left during the gap ends")
        XCTAssertEqual(gapSnapshot.first { $0.session == salt.hasher.session("s2") }?.state, .waitingApproval)

        channel.push(id: "21", event: "session_updated", data: json(["seq": 21, "sessionId": "s2", "type": "session_updated",
                                                                   "payload": ["id": "s2", "activity": "active", "isTerminated": true]]))
        try await eventually { sink.events.count == 2 }
        XCTAssertEqual(sink.events[1].state, .cancelled)
        XCTAssertFalse(sink.events[1].replayed)
    }

    /// Shapes recorded from a real Agent Orchestrator 0.13.3 daemon on 5 Oct 2026.
    private func liveSession(_ id: String, activity: String, status: String, terminated: Bool = false, harness: String = "claude-code") -> [String: Any] {
        ["id": id, "projectId": "timing", "kind": "worker", "harness": harness, "status": status, "displayStatus": "Working",
         "isTerminated": terminated, "activity": ["state": activity, "lastActivityAt": "2026-10-05T10:19:00.296338Z"],
         "statusReadiness": "ready", "provisionState": "ready", "createdAt": "2026-10-04T21:32:46Z", "prs": []]
    }

    func testIdOnlyUpdateRefetchesInsteadOfEndingTheRow() async throws {
        setSessions([liveSession("timing-1", activity: "active", status: "working")])
        let adapter = makeAdapter()
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        defer { adapter.stop() }
        try await eventually { sink.snapshots.count == 1 && self.channels.count == 1 && self.channels[0].isOpen }
        let row = try XCTUnwrap(sink.snapshots[0].first)
        XCTAssertEqual(row.state, .running)
        XCTAssertEqual(row.project, "timing", "project name comes from /api/v1/projects")
        XCTAssertEqual(row.engine, .claude)
        assertNoLeak(sink.snapshots[0], of: ["/Users", "private"])

        let channel = channels[0]
        // A change notice with no state, while nothing changed: no event at all.
        channel.push(id: "1586", event: "session_updated", data: json(["seq": 1586, "projectId": "timing", "sessionId": "timing-1",
                                                                      "type": "session_updated", "payload": ["id": "timing-1"]]))
        try await eventually { adapter.lastSequence == 1586 }
        XCTAssertTrue(sink.events.isEmpty, "an id-only notice must never end a running row")

        // The session now waits for an approval; the notice still has no state.
        setSessions([liveSession("timing-1", activity: "blocked", status: "needs_input")])
        channel.push(id: "1587", event: "session_updated", data: json(["seq": 1587, "projectId": "timing", "sessionId": "timing-1",
                                                                      "type": "session_updated", "payload": ["id": "timing-1"]]))
        try await eventually { sink.events.count == 1 }
        XCTAssertEqual(sink.events[0].state, .waitingApproval)

        // The turn ends: AO goes back to idle without an outcome. One visible Ended, never Completed.
        setSessions([liveSession("timing-1", activity: "idle", status: "idle")])
        channel.push(id: "1588", event: "session_updated", data: json(["seq": 1588, "projectId": "timing", "sessionId": "timing-1",
                                                                      "type": "session_updated", "payload": ["id": "timing-1", "activity": "idle", "isTerminated": false]]))
        try await eventually { sink.events.count == 2 }
        XCTAssertEqual(sink.events[1].state, .ended)
        XCTAssertFalse(sink.events[1].replayed, "the end of a live turn must signal")
        channel.push(id: "1589", event: "session_updated", data: json(["seq": 1589, "projectId": "timing", "sessionId": "timing-1",
                                                                      "type": "session_updated", "payload": ["id": "timing-1", "activity": "idle", "isTerminated": false]]))
        try await eventually { adapter.lastSequence == 1589 }
        XCTAssertEqual(sink.events.count, 2, "a repeated idle notice does not signal twice")

        // Session-less catalog updates are ignored.
        channel.push(id: "1590", event: "session_updated", data: json(["seq": 1590, "projectId": "timing", "type": "session_updated",
                                                                      "payload": ["kind": "model_catalog", "agentId": "grok"]]))
        try await eventually { adapter.lastSequence == 1590 }
        XCTAssertEqual(sink.events.count, 2)
    }

    func testCreatedPayloadWithStringActivityIsAccepted() {
        XCTAssertEqual(AgentOrchestratorAdapter.map(activity: "idle", isTerminated: false, status: nil), nil)
        XCTAssertEqual(AgentOrchestratorAdapter.map(activity: "exited", isTerminated: false, status: "exited"), .ended)
    }

    func testMappingTable() {
        XCTAssertEqual(AgentOrchestratorAdapter.map(activity: "active", isTerminated: false, status: "working"), .running)
        XCTAssertEqual(AgentOrchestratorAdapter.map(activity: "waiting_input", isTerminated: false, status: "needs_input"), .waitingInput)
        XCTAssertEqual(AgentOrchestratorAdapter.map(activity: "blocked", isTerminated: false, status: "needs_input"), .waitingApproval)
        XCTAssertEqual(AgentOrchestratorAdapter.map(activity: nil, isTerminated: false, status: "needs_input"), .waitingInput)
        XCTAssertEqual(AgentOrchestratorAdapter.map(activity: nil, isTerminated: false, status: "working"), .running)
        XCTAssertEqual(AgentOrchestratorAdapter.map(activity: "active", isTerminated: true, status: "terminated"), .cancelled)
        XCTAssertEqual(AgentOrchestratorAdapter.map(activity: "exited", isTerminated: false, status: "exited"), .ended)
        XCTAssertNil(AgentOrchestratorAdapter.map(activity: "idle", isTerminated: false, status: "idle"))
        XCTAssertNil(AgentOrchestratorAdapter.map(activity: nil, isTerminated: false, status: "ci_failed"))
        XCTAssertNil(AgentOrchestratorAdapter.map(activity: nil, isTerminated: false, status: "mergeable"))
        XCTAssertNil(AgentOrchestratorAdapter.map(activity: nil, isTerminated: false, status: "no_signal"))
    }

    func testProbeWithoutStateDirectoryIsNotInstalled() async {
        let missing = salt.directory.appendingPathComponent("absent")
        let adapter = AgentOrchestratorAdapter(configuration: .init(stateDirectory: missing, saltDirectory: salt.directory))
        await assertProbe(adapter, .notInstalled)
        XCTAssertNil(adapter.readRunFile())
        XCTAssertNil(adapter.resolveBaseURL())
    }

    func testRunFileDiscoveryUsesLoopbackPort() throws {
        let runFile = salt.directory.appendingPathComponent("running.json")
        try Data(#"{"pid": 4242, "port": 3101, "startedAt": "2026-10-05T09:00:00Z", "owner": "app"}"#.utf8).write(to: runFile)
        let adapter = AgentOrchestratorAdapter(configuration: .init(stateDirectory: salt.directory, saltDirectory: salt.directory))
        XCTAssertEqual(adapter.readRunFile(), .init(pid: 4242, port: 3101, startedAt: "2026-10-05T09:00:00Z"))
        XCTAssertEqual(adapter.resolveBaseURL(), URL(string: "http://127.0.0.1:3101"))
    }
}

private final class Channels: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [LocalTestServer.SSEChannel] = []
    func append(_ channel: LocalTestServer.SSEChannel) { lock.lock(); items.append(channel); lock.unlock() }
    var count: Int { lock.lock(); defer { lock.unlock() }; return items.count }
    subscript(_ index: Int) -> LocalTestServer.SSEChannel { lock.lock(); defer { lock.unlock() }; return items[index] }
}

private final class SessionsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [[String: Any]] = []
    var rows: [[String: Any]] {
        get { lock.lock(); defer { lock.unlock() }; return storage }
        set { lock.lock(); storage = newValue; lock.unlock() }
    }
}
