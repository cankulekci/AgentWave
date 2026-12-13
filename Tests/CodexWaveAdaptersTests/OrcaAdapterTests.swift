import CodexWaveCore
import CodexWaveTestSupport
import XCTest
@testable import CodexWaveAdapters

@MainActor
final class OrcaAdapterTests: XCTestCase {
    private var salt: TemporarySalt!
    private let binary = URL(fileURLWithPath: "/Applications/Orca.app/Contents/Resources/bin/orca")
    private let worktreePath = "/Users/someone/secret/projects/my-repo"

    override func setUpWithError() throws {
        salt = try TemporarySalt()
    }

    struct Agent {
        var paneKey: String
        var state: String
        var agentType: String? = "claude"
        var interrupted = false
        var parent: String? = nil
    }

    nonisolated func envelope(_ agents: [Agent], runtimeID: String = "runtime-123") -> String {
        let rows: [[String: Any]] = agents.map { agent in
            var row: [String: Any] = [
                "paneKey": agent.paneKey, "parentPaneKey": agent.parent as Any, "state": agent.state,
                "prompt": "fix the login bug in /Users/someone/secret", "taskTitle": NSNull(), "displayName": NSNull(),
                "lastAssistantMessage": "done", "toolName": NSNull(), "toolInput": NSNull(),
                "interrupted": agent.interrupted, "stateStartedAt": 1_700_000_000_000, "updatedAt": 1_700_000_001_000
            ]
            if let type = agent.agentType { row["agentType"] = type }
            return row
        }
        let worktree: [String: Any] = [
            "worktreeId": "wt-1", "repoId": "repo-1", "repo": "my-repo", "path": worktreePath, "branch": "main",
            "isArchived": false, "isMainWorktree": true, "hasHostSidebarActivity": false, "parentWorktreeId": NSNull(),
            "childWorktreeIds": [], "displayName": "my-repo", "workspaceStatus": "", "sortOrder": 0,
            "linkedIssue": NSNull(), "linkedPR": NSNull(), "linkedLinearIssue": NSNull(), "linkedGitLabMR": NSNull(),
            "linkedGitLabIssue": NSNull(), "comment": "", "isPinned": false, "isActive": true, "unread": false,
            "liveTerminalCount": 1, "hasAttachedPty": true, "lastOutputAt": NSNull(), "preview": "",
            "status": agents.contains { $0.state == "working" } ? "working" : "active", "agents": rows
        ]
        return json([
            "id": "local", "ok": true,
            "result": ["worktrees": [worktree], "totalCount": 1, "truncated": false],
            "_meta": ["runtimeId": runtimeID]
        ])
    }

    static let runtimeUnavailable = """
    {"id":"local","ok":false,"error":{"code":"runtime_unavailable","message":"Could not read Orca runtime metadata at /Users/x/Library/Application Support/orca/orca-runtime.json. Start the Orca app first."},"_meta":{"runtimeId":null}}
    """

    private func makeAdapter(runner: FakeCommandRunner, clock: TestClock = TestClock(), binary: URL? = nil) -> OrcaAdapter {
        let resolved = binary ?? self.binary
        return OrcaAdapter(configuration: .init(
            binary: { resolved }, runtimeMetadataURL: salt.directory.appendingPathComponent("orca-runtime.json"),
            saltDirectory: salt.directory, runner: runner, clock: clock))
    }

    func testWorkingAndPermissionRowsMapToHashedEventsWithoutPaths() async throws {
        let runner = FakeCommandRunner(outputs: [CommandOutput(text: envelope([
            Agent(paneKey: "tab1:leafA", state: "working", agentType: "claude"),
            Agent(paneKey: "tab1:leafB", state: "waiting", agentType: "codex", parent: "tab1:leafA"),
            Agent(paneKey: "tab1:leafC", state: "done", agentType: "pi")
        ]))])
        let adapter = makeAdapter(runner: runner)
        let sink = AdapterSink(); sink.attach(adapter)

        await adapter.pollOnce()

        XCTAssertEqual(runner.calls, [["worktree", "ps", "--json"]])
        XCTAssertEqual(runner.executablesUsed, [binary])
        XCTAssertEqual(sink.snapshots.count, 1)
        let events = sink.snapshots[0]
        XCTAssertEqual(events.count, 2, "idle agent with an open terminal has no row")
        let running = try XCTUnwrap(events.first { $0.state == .running })
        let approval = try XCTUnwrap(events.first { $0.state == .waitingApproval })
        XCTAssertEqual(running.integration, .orca)
        XCTAssertEqual(running.engine, .claude)
        XCTAssertEqual(approval.engine, .codex)
        XCTAssertEqual(running.project, "my-repo")
        XCTAssertEqual(running.source, .host)
        XCTAssertEqual(running.instance, salt.hasher.instance("runtime-123"))
        XCTAssertEqual(running.session, salt.hasher.session("tab1:leafA"))
        XCTAssertEqual(approval.parent, running.session)
        assertHashed(running.instance); assertHashed(running.session); assertHashed(approval.requestID)
        assertNoLeak(events, of: ["/Users", "secret", "tab1:leafA", "runtime-123", "fix the login"])
        XCTAssertFalse(approval.replayed)
        XCTAssertEqual(running.startedAt, Date(timeIntervalSince1970: 1_700_000_000))
        if case .connected = adapter.health {} else { XCTFail("expected connected, got \(adapter.health)") }
        XCTAssertTrue(adapter.anyWorking)
        XCTAssertEqual(adapter.nextInterval, 2)
    }

    func testInterruptedAgentIsCancelledOnceAndVanishedAgentEnds() async throws {
        let runner = FakeCommandRunner(outputs: [
            CommandOutput(text: envelope([Agent(paneKey: "a", state: "working"), Agent(paneKey: "b", state: "working")])),
            CommandOutput(text: envelope([Agent(paneKey: "a", state: "done", interrupted: true)])),
            CommandOutput(text: envelope([Agent(paneKey: "a", state: "done", interrupted: true)]))
        ])
        let adapter = makeAdapter(runner: runner)
        let sink = AdapterSink(); sink.attach(adapter)

        await adapter.pollOnce()
        XCTAssertEqual(sink.snapshots.count, 1)
        XCTAssertEqual(adapter.nextInterval, 2)

        await adapter.pollOnce()
        XCTAssertEqual(sink.events.map(\.state).sorted { $0.rawValue < $1.rawValue }, [.cancelled, .ended])
        let cancelled = try XCTUnwrap(sink.events.first { $0.state == .cancelled })
        XCTAssertEqual(cancelled.session, salt.hasher.session("a"))
        XCTAssertFalse(cancelled.replayed)
        let ended = try XCTUnwrap(sink.events.first { $0.state == .ended })
        XCTAssertEqual(ended.session, salt.hasher.session("b"))
        XCTAssertFalse(ended.replayed)
        XCTAssertFalse(adapter.anyWorking)
        XCTAssertEqual(adapter.nextInterval, 5)

        await adapter.pollOnce()
        XCTAssertEqual(sink.events.count, 2, "cancellation is reported once")
    }

    func testSettledAgentLeavesSilently() async throws {
        let runner = FakeCommandRunner(outputs: [
            CommandOutput(text: envelope([Agent(paneKey: "a", state: "working")])),
            CommandOutput(text: envelope([Agent(paneKey: "a", state: "done")]))
        ])
        let adapter = makeAdapter(runner: runner)
        let sink = AdapterSink(); sink.attach(adapter)
        await adapter.pollOnce()
        await adapter.pollOnce()
        XCTAssertEqual(sink.events.count, 1)
        XCTAssertEqual(sink.events[0].state, .ended)
        XCTAssertTrue(sink.events[0].replayed, "no result is claimed for a plain turn end")
    }

    func testRuntimeUnavailableMeansInstalledNotConnected() async throws {
        let runner = FakeCommandRunner(outputs: [
            CommandOutput(text: envelope([Agent(paneKey: "a", state: "working")])),
            CommandOutput(text: Self.runtimeUnavailable)
        ])
        let adapter = makeAdapter(runner: runner)
        let sink = AdapterSink(); sink.attach(adapter)
        await assertProbe(adapter, .installed)

        await adapter.pollOnce()
        XCTAssertTrue(adapter.health.isConnected)
        await adapter.pollOnce()
        XCTAssertEqual(adapter.health, .installed)
        XCTAssertEqual(sink.losses, 1)
        XCTAssertTrue(sink.events.isEmpty)
        XCTAssertEqual(adapter.nextInterval, 5)

        // Coming back is a fresh snapshot, not a stream of events.
        runner.setHandler { _ in CommandOutput(text: self.envelope([Agent(paneKey: "a", state: "working")])) }
        await adapter.pollOnce()
        XCTAssertEqual(sink.snapshots.count, 2)
        XCTAssertTrue(adapter.health.isConnected)
    }

    func testMissingBinaryIsNotInstalledAndNeverRunsAnything() async throws {
        let runner = FakeCommandRunner()
        let adapter = OrcaAdapter(configuration: .init(binary: { nil }, saltDirectory: salt.directory, runner: runner))
        await assertProbe(adapter, .notInstalled)
        await adapter.pollOnce()
        XCTAssertEqual(adapter.health, .notInstalled)
        XCTAssertTrue(runner.calls.isEmpty)
    }

    func testPollsNeverOverlap() async throws {
        let runner = FakeCommandRunner(outputs: [CommandOutput(text: envelope([Agent(paneKey: "a", state: "working")]))])
        runner.latency = 0.02
        let clock = TestClock()
        let adapter = makeAdapter(runner: runner, clock: clock)
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        adapter.start()
        async let overlapping: Void = adapter.pollOnce()
        await overlapping
        try await eventually { adapter.pollCount >= 4 }
        adapter.stop()
        XCTAssertEqual(runner.maxConcurrency, 1)
        XCTAssertTrue(clock.sleeps.allSatisfy { $0 == 2 }, "working agents poll every 2 s: \(clock.sleeps)")
        XCTAssertEqual(sink.losses, 1)
    }

    func testCommandFailureIsReportedWithoutDetails() async throws {
        let runner = FakeCommandRunner { _ in throw CommandRunnerError.timedOut }
        let adapter = makeAdapter(runner: runner)
        await adapter.pollOnce()
        XCTAssertEqual(adapter.health, .failed("orca command failed"))
    }

    func testStateMapping() {
        XCTAssertEqual(OrcaAdapter.state(for: ["state": "working"]), .active(.running))
        XCTAssertEqual(OrcaAdapter.state(for: ["state": "waiting"]), .active(.waitingApproval))
        XCTAssertEqual(OrcaAdapter.state(for: ["state": "blocked"]), .active(.waitingApproval))
        XCTAssertEqual(OrcaAdapter.state(for: ["state": "done", "interrupted": true]), .interrupted)
        XCTAssertEqual(OrcaAdapter.state(for: ["state": "done", "mainAgent": ["state": "done", "outcome": "cancellation", "stateStartedAt": 1]]), .interrupted)
        XCTAssertEqual(OrcaAdapter.state(for: ["state": "done"]), .idle)
        XCTAssertEqual(OrcaAdapter.state(for: ["state": "working", "interrupted": true]), .active(.running))
    }
}
