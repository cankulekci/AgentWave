import XCTest
@testable import CodexWaveCore

/// Schema-2 identity: many conversations per process, per-request approvals,
/// generations, and privacy of the written files.
final class SessionIdentityTests: XCTestCase {
    private var directory: URL!
    private var pid: Int32 { Int32(ProcessInfo.processInfo.processIdentifier) }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("codexwave-identity-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    @discardableResult
    private func emit(_ fields: [String: Any]) throws -> CodexNotifyEvent {
        var raw: [String: Any] = ["schema": 2, "integration": "claude", "pid": Int(pid), "cwd": "/Users/me/secret/project"]
        for (key, value) in fields { raw[key] = value }
        XCTAssertTrue(try SignalEmitter.emit(raw: raw, directory: directory))
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("notify-") }
        let events = try urls.map { url -> CodexNotifyEvent in
            defer { try? FileManager.default.removeItem(at: url) }
            return try XCTUnwrap(CodexNotifyEvent.parse(json: String(contentsOf: url)))
        }
        return try XCTUnwrap(events.max { ($0.sequence ?? 0, $0.occurredAt ?? .distantPast) < ($1.sequence ?? 0, $1.occurredAt ?? .distantPast) })
    }

    @MainActor
    func testTwoConversationsInOneProcessAreTrackedSeparately() throws {
        let tracker = ActivityTracker(directory: directory)
        var outcomes: [(String, SignalKind)] = []
        tracker.onOutcome = { outcomes.append(($0.key.session, $1)) }
        let a = try emit(["session": "conversation-a", "state": "running"])
        let b = try emit(["session": "conversation-b", "state": "running"])
        tracker.receive(a)
        tracker.receive(b)
        XCTAssertEqual(tracker.sessions.count, 2)
        XCTAssertNotEqual(a.session, b.session)
        XCTAssertTrue(IdentityHash.isHashed(try XCTUnwrap(a.session)))
        tracker.receive(try emit(["session": "conversation-a", "state": "completed"]))
        XCTAssertEqual(tracker.sessions.count, 1)
        XCTAssertEqual(tracker.sessions.values.first?.key.session, b.session)
        XCTAssertEqual(outcomes.map(\.1), [.success])
        XCTAssertEqual(outcomes.first?.0, a.session)
    }

    @MainActor
    func testSubAgentCountsBelongToTheirParentAndOnlyAttentionSignals() throws {
        let tracker = ActivityTracker(directory: directory)
        var outcomes: [SignalKind] = []
        tracker.onOutcome = { outcomes.append($1) }
        let parent = try emit(["session": "same-session-id", "instance": "first-client", "state": "running"])
        let unrelated = try emit(["session": "same-session-id", "instance": "second-client", "state": "running"])
        tracker.receive(parent)
        tracker.receive(unrelated)
        XCTAssertEqual(parent.session, unrelated.session)

        let child = try emit(["session": "child", "parent": "same-session-id",
                              "instance": "first-client", "state": "running"])
        XCTAssertEqual(child.parent, parent.session)
        tracker.receive(child)
        let parentKey = try XCTUnwrap(parent.sessionKey?.baseKey)
        let unrelatedKey = try XCTUnwrap(unrelated.sessionKey?.baseKey)
        XCTAssertEqual(tracker.sessions.values.first { $0.key.baseKey == parentKey }?.childCount, 1)
        XCTAssertEqual(tracker.sessions.values.first { $0.key.baseKey == unrelatedKey }?.childCount, 0)

        let approval = try emit(["session": "child", "instance": "first-client", "state": "waiting_approval"])
        XCTAssertEqual(approval.parent, parent.session, "a later hook without a parent field must retain the relationship")
        tracker.receive(approval)
        let completion = try emit(["session": "child", "instance": "first-client", "state": "completed"])
        XCTAssertEqual(completion.parent, parent.session)
        tracker.receive(completion)
        XCTAssertEqual(tracker.sessions.values.first { $0.key.baseKey == parentKey }?.childCount, 0)
        XCTAssertEqual(outcomes, [.approval])

        tracker.receive(try emit(["session": "same-session-id", "instance": "first-client", "state": "completed"]))
        XCTAssertEqual(outcomes, [.approval, .success])
    }

    @MainActor
    func testResolvingOneApprovalKeepsTheOthersWaiting() throws {
        let tracker = ActivityTracker(directory: directory)
        var outcomes: [SignalKind] = []
        tracker.onOutcome = { outcomes.append($1) }
        tracker.receive(try emit(["session": "s", "state": "running"]))
        tracker.receive(try emit(["session": "s", "state": "waiting_approval", "request_id": "req-1"]))
        tracker.receive(try emit(["session": "s", "state": "waiting_approval", "request_id": "req-2"]))
        let session = try XCTUnwrap(tracker.sessions.values.first)
        XCTAssertEqual(session.state, .waitingApproval)
        XCTAssertEqual(session.pendingRequests.count, 2)
        XCTAssertEqual(outcomes, [.approval, .approval], "each distinct request signals once")
        tracker.receive(try emit(["session": "s", "state": "running", "request_id": "req-1"]))
        XCTAssertEqual(tracker.sessions.values.first?.state, .waitingApproval)
        XCTAssertEqual(tracker.sessions.values.first?.pendingRequests.count, 1)
        tracker.receive(try emit(["session": "s", "state": "running", "request_id": "req-2"]))
        XCTAssertEqual(tracker.sessions.values.first?.state, .running)
        XCTAssertTrue(tracker.sessions.values.first?.pendingRequests.isEmpty ?? false)
        XCTAssertEqual(outcomes, [.approval, .approval])
    }

    @MainActor
    func testLateResultForAnEarlierTurnCannotEndTheNewTurn() throws {
        let tracker = ActivityTracker(directory: directory)
        var outcomes: [SignalKind] = []
        tracker.onOutcome = { outcomes.append($1) }
        tracker.receive(try emit(["session": "s", "turn": "t1", "state": "running"]))
        let late = try emit(["session": "s", "turn": "t1", "state": "completed"])
        tracker.receive(try emit(["session": "s", "turn": "t2", "state": "running"]))
        tracker.receive(late)
        XCTAssertEqual(tracker.sessions.values.first?.state, .running, "a result for an earlier turn cannot end the new turn")
        tracker.receive(try emit(["session": "s", "turn": "t2", "state": "cancelled"]))
        XCTAssertTrue(tracker.sessions.isEmpty)
        XCTAssertEqual(outcomes, [.cancelled])
    }

    @MainActor
    func testReusedSessionIdentifierAfterAResultStartsANewGeneration() throws {
        let tracker = ActivityTracker(directory: directory)
        var outcomes: [SignalKind] = []
        tracker.onOutcome = { outcomes.append($1) }
        tracker.receive(try emit(["session": "s", "turn": "t1", "state": "running"]))
        let first = try XCTUnwrap(tracker.sessions.values.first)
        let done = try emit(["session": "s", "turn": "t1", "state": "completed"])
        tracker.receive(done)
        tracker.receive(done)
        tracker.receive(try emit(["session": "s", "turn": "t1", "state": "running"]))
        let second = try XCTUnwrap(tracker.sessions.values.first)
        XCTAssertGreaterThan(second.key.generation, first.key.generation)
        XCTAssertNotEqual(second.id, first.id)
        tracker.receive(try emit(["session": "s", "turn": "t1", "state": "completed"]))
        XCTAssertEqual(outcomes, [.success, .success], "the same turn id reused by the provider is still a second result")
    }

    @MainActor
    func testWaitingInputAndFinishingAreRowStatesWithExpectedSignals() throws {
        let tracker = ActivityTracker(directory: directory)
        var outcomes: [SignalKind] = []
        tracker.onOutcome = { outcomes.append($1) }
        tracker.receive(try emit(["session": "s", "state": "running"]))
        tracker.receive(try emit(["session": "s", "state": "waiting_input"]))
        XCTAssertEqual(tracker.sessions.values.first?.state, .waitingInput)
        tracker.receive(try emit(["session": "s", "state": "finishing"]))
        XCTAssertEqual(tracker.sessions.values.first?.state, .finishing)
        XCTAssertEqual(outcomes, [.input])
        tracker.receive(try emit(["session": "s", "state": "failed"]))
        XCTAssertEqual(outcomes, [.input, .failure])
    }

    @MainActor
    func testConnectionLossMarksUnknownWithoutClaimingAResult() throws {
        let tracker = ActivityTracker(directory: directory)
        var outcomes: [SignalKind] = []
        tracker.onOutcome = { outcomes.append($1) }
        var event = CodexNotifyEvent(type: "state:running", schema: 2, integration: .orca, engine: .claude,
                                     instance: String(repeating: "a", count: 16), session: String(repeating: "b", count: 16),
                                     state: .running, project: "demo")
        event.source = .host
        tracker.receive(event)
        XCTAssertEqual(tracker.sessions.count, 1)
        XCTAssertEqual(tracker.sessions.values.first?.title, "Orca · Claude · demo")
        tracker.markConnectionLost(integration: .orca)
        XCTAssertEqual(tracker.sessions.values.first?.state, .unknown)
        XCTAssertTrue(outcomes.isEmpty)
        tracker.applySnapshot(integration: .orca, events: [])
        XCTAssertTrue(tracker.sessions.isEmpty)
        XCTAssertTrue(outcomes.isEmpty)
    }

    @MainActor
    func testReplayedSnapshotCompletionsAreSilentButApprovalsSurface() throws {
        let tracker = ActivityTracker(directory: directory)
        var outcomes: [SignalKind] = []
        tracker.onOutcome = { outcomes.append($1) }
        var done = CodexNotifyEvent(type: "state:completed", schema: 2, integration: .agentOrchestrator,
                                    instance: String(repeating: "a", count: 16), session: String(repeating: "c", count: 16),
                                    state: .completed, project: "old")
        done.source = .host
        done.replayed = true
        var waiting = CodexNotifyEvent(type: "state:waiting_approval", schema: 2, integration: .agentOrchestrator,
                                       instance: String(repeating: "a", count: 16), session: String(repeating: "d", count: 16),
                                       state: .waitingApproval, project: "live")
        waiting.source = .host
        tracker.applySnapshot(integration: .agentOrchestrator, events: [done, waiting])
        XCTAssertEqual(outcomes, [.approval])
        XCTAssertEqual(tracker.sessions.count, 1)
    }

    func testWrittenFilesContainOnlyHashedIdentifiersAndNoPaths() throws {
        try emit(["session": "my-secret-session-id", "turn": "turn-77", "request_id": "toolu_123",
                  "parent": "parent-session", "state": "waiting_approval", "prompt": "secret prompt",
                  "transcript_path": "/Users/me/transcript.jsonl", "process_start_usec": 1, "owner_bundle_id": "made.up"])
        for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where url.pathExtension == "json" {
            let text = try String(contentsOf: url)
            for forbidden in ["my-secret-session-id", "turn-77", "toolu_123", "parent-session", "secret prompt",
                              "/Users/me", "transcript", "made.up", "\"cwd\""] {
                XCTAssertFalse(text.contains(forbidden), "\(url.lastPathComponent) leaks \(forbidden)")
            }
            let event = try XCTUnwrap(CodexNotifyEvent.parse(json: text))
            XCTAssertEqual(event.project, "project")
            XCTAssertNotEqual(event.processStartIdentifier, 1)
            XCTAssertTrue(IdentityHash.isHashed(try XCTUnwrap(event.requestID)))
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        }
        let salt = directory.appendingPathComponent(IdentitySalt.fileName)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: salt.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertEqual(try Data(contentsOf: salt).count, IdentitySalt.byteCount)
    }

    func testUnknownStateAndIntegrationAreRejected() throws {
        XCTAssertFalse(try SignalEmitter.emit(raw: ["schema": 2, "integration": "claude", "state": "exploded", "pid": Int(pid)], directory: directory))
        XCTAssertFalse(try SignalEmitter.emit(raw: ["schema": 2, "integration": "skynet", "state": "running", "pid": Int(pid)], directory: directory))
        XCTAssertFalse(try SignalEmitter.emit(raw: ["schema": 2, "integration": "claude", "state": "running", "pid": 1], directory: directory), "an active state needs a live, owned process identity")
        XCTAssertNil(CodexNotifyEvent.parse(json: #"{"schema":2,"integration":"claude","state":"maybe"}"#))
    }

    func testLegacyMarkerMigratesToSchemaTwo() throws {
        let legacy = directory.appendingPathComponent("active-claude-\(pid).json")
        let birth = try XCTUnwrap(ProcessIdentity.startIdentifier(processID: pid))
        let object: [String: Any] = ["type": "codexwave-agent-start", "agent": "claude", "pid": Int(pid),
                                     "process_start_usec": birth, "project": "demo", "occurred_at": Date().timeIntervalSince1970]
        try JSONSerialization.data(withJSONObject: object).write(to: legacy)
        let stale = directory.appendingPathComponent("active-pi-999999.json")
        try JSONSerialization.data(withJSONObject: ["type": "codexwave-agent-start", "agent": "pi", "pid": 999999, "process_start_usec": 5]).write(to: stale)
        SignalEmitter.migrateLegacyMarkers(directory: directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        let markers = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("active-claude-") }
        XCTAssertEqual(markers.count, 1)
        let event = try XCTUnwrap(MarkerStore.read(markers[0]))
        XCTAssertEqual(event.schema, 2)
        XCTAssertEqual(event.state, .running)
        XCTAssertEqual(event.project, "demo")
        XCTAssertEqual(MarkerStore.fileName(for: try XCTUnwrap(event.sessionKey)), markers[0].lastPathComponent)
    }

    func testSettingsMigrationPreservesEightAgentsAndStartsNewOnesOff() {
        let upgraded = SettingsMigration.enabledIntegrations(legacyEnabledAgents: ["codex", "pi", "command", "bogus"])
        XCTAssertEqual(upgraded, ["codex", "pi"])
        let fresh = SettingsMigration.enabledIntegrations(legacyEnabledAgents: nil)
        XCTAssertTrue(fresh.contains("hermes"))
        XCTAssertFalse(fresh.contains("orca"))
        XCTAssertEqual(fresh.count, IntegrationID.agents.count)
        XCTAssertEqual(SettingsMigration.sanitizedEnabledIntegrations(["t3code", "nope"]), ["t3code"])
    }

    func testHistoryLabelsAcceptHostEngineProjectAndRejectProse() {
        XCTAssertTrue(CompletionHistory.isMetadataLabel("T3 Code · Codex · project"))
        XCTAssertTrue(CompletionHistory.isMetadataLabel("Hermes · project"))
        XCTAssertTrue(CompletionHistory.isMetadataLabel("Orca notification"))
        XCTAssertFalse(CompletionHistory.isMetadataLabel("Here is the answer · project"))
        XCTAssertFalse(CompletionHistory.isMetadataLabel("Codex · secret · leak · more"))
    }
}
