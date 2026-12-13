import XCTest
import Foundation
@testable import CodexWaveCore

final class ActivityFeaturesTests: XCTestCase {
    func testSiblingSessionsSurviveWrapperDeduplication() {
        let root = snapshot(pid: 10, ancestors: [])
        let child = snapshot(pid: 11, ancestors: [10])
        let other = snapshot(pid: 20, ancestors: [])
        XCTAssertEqual(SessionProcessPolicy.roots([root, child, other]).map(\.session.processID), [10, 20])
    }

    @MainActor
    func testFinishingOneOfTwoSameAgentSessionsReportsOnlyThatSession() {
        let tracker = ActivityTracker()
        var ended: [Int32?] = []
        tracker.onOutcome = { session, kind in
            XCTAssertEqual(kind, .ended)
            ended.append(session.processID)
        }
        let a = snapshot(pid: 101, ancestors: [])
        let b = snapshot(pid: 102, ancestors: [])
        tracker.apply([a, b])
        tracker.apply([b])
        XCTAssertEqual(ended, [101])
        XCTAssertEqual(tracker.sessions.values.map(\.processID), [102])
        tracker.apply([b])
        XCTAssertEqual(ended, [101])
    }

    func testApprovalRemindersStopAfterAcknowledgementAndRestartForNewApproval() {
        let start = Date(timeIntervalSince1970: 1000)
        var session = ActivitySession(agent: .claude, processID: 10, birth: 1,
                                      project: "demo", startedAt: start, source: .notify)
        session.receive(kind: .approval, at: start.addingTimeInterval(5))
        XCTAssertFalse(session.reminderIsDue(at: start.addingTimeInterval(64), interval: 60))
        XCTAssertTrue(session.reminderIsDue(at: start.addingTimeInterval(65), interval: 60))
        session.reminderAcknowledged = true
        session.receive(kind: .approval, at: start.addingTimeInterval(6))
        XCTAssertFalse(session.reminderIsDue(at: start.addingTimeInterval(90), interval: 60))
        session.receive(kind: .running, at: start.addingTimeInterval(95))
        XCTAssertNil(session.approvalSince)
        session.receive(kind: .approval, at: start.addingTimeInterval(100))
        XCTAssertTrue(session.reminderIsDue(at: start.addingTimeInterval(160), interval: 60))
    }

    func testOldEventsCannotRegressSession() {
        var session = ActivitySession(agent: .claude, processID: 10, birth: 1,
                                      project: nil, startedAt: Date(timeIntervalSince1970: 10), source: .notify)
        session.receive(kind: .running, at: Date(timeIntervalSince1970: 30))
        session.receive(kind: .approval, at: Date(timeIntervalSince1970: 20))
        XCTAssertEqual(session.kind, .running)
    }

    @MainActor
    func testApprovalRestoreResumeSettleAndDuplicateDelivery() throws {
        let fixture = try EventFixture()
        defer { fixture.remove() }
        let tracker = ActivityTracker(directory: fixture.directory)
        var outcomes: [SignalKind] = []
        tracker.onOutcome = { _, kind in outcomes.append(kind) }
        tracker.receive(try fixture.emit("codexwave-agent-start"))
        let approval = try fixture.emit("codexwave-approval-requested")
        tracker.receive(approval)
        let id = try XCTUnwrap(tracker.sessions.keys.first)
        XCTAssertEqual(tracker.sessions[id]?.kind, .approval)
        tracker.acknowledge(id)
        tracker.receive(approval)
        XCTAssertEqual(tracker.sessions[id]?.reminderAcknowledged, true)
        XCTAssertEqual(outcomes, [.approval])
        let restored = ActivityTracker(directory: fixture.directory)
        restored.receive(approval)
        XCTAssertEqual(restored.sessions.values.first?.kind, .approval)
        tracker.receive(try fixture.emit("codexwave-agent-resumed"))
        XCTAssertEqual(tracker.sessions[id]?.kind, .running)
        let settled = try fixture.emit("codexwave-agent-settled")
        tracker.receive(settled)
        tracker.receive(settled)
        XCTAssertTrue(tracker.sessions.isEmpty)
        XCTAssertEqual(outcomes, [.approval, .success])
    }

    @MainActor
    func testMissedSettleAndStaleStartCannotLeaveAnActiveSession() throws {
        let fixture = try EventFixture()
        defer { fixture.remove() }
        let tracker = ActivityTracker(directory: fixture.directory)
        let start = try fixture.emit("codexwave-agent-start")
        tracker.receive(start)
        XCTAssertEqual(tracker.sessions.count, 1)
        _ = try fixture.emit("codexwave-agent-settled")
        tracker.prune()
        XCTAssertTrue(tracker.sessions.isEmpty)
        tracker.receive(start)
        XCTAssertTrue(tracker.sessions.isEmpty)
    }

    @MainActor
    func testLatePreviousTurnCompletionDoesNotRemoveNewTurn() throws {
        let fixture = try EventFixture()
        defer { fixture.remove() }
        let tracker = ActivityTracker(directory: fixture.directory)
        tracker.receive(try fixture.emit("codexwave-agent-start"))
        let previousEnd = try fixture.emit("codexwave-agent-settled")
        tracker.receive(try fixture.emit("codexwave-agent-start"))
        tracker.receive(previousEnd)
        XCTAssertEqual(tracker.sessions.values.first?.kind, .running)
    }

    @MainActor
    func testProcessFallbackDoesNotDuplicateManagedCompletion() throws {
        let fixture = try EventFixture()
        defer { fixture.remove() }
        let tracker = ActivityTracker(directory: fixture.directory)
        var outcomes: [SignalKind] = []
        tracker.onOutcome = { _, kind in outcomes.append(kind) }
        let pid = Int32(ProcessInfo.processInfo.processIdentifier)
        let process = ProcessSessionSnapshot(session: ActivitySession(agent: .claude, processID: pid,
            birth: try XCTUnwrap(ProcessIdentity.startIdentifier(processID: pid)), project: nil, source: .process), ancestors: [])
        tracker.apply([process])
        tracker.receive(try fixture.emit("codexwave-agent-start"))
        XCTAssertEqual(tracker.sessions.count, 1)
        XCTAssertEqual(tracker.sessions.values.first?.source, .notify)
        tracker.receive(try fixture.emit("codexwave-agent-settled"))
        tracker.apply([process])
        tracker.apply([])
        XCTAssertTrue(tracker.sessions.isEmpty)
        XCTAssertEqual(outcomes, [.success])
    }

    func testBrightRoomSkipsLightForCompletionsAndApprovalsButPreservesOtherChannels() {
        let profile = SignalProfile(sound: true)
        let completion = DeliveryDecision.evaluate(profile: profile, kind: .success, hardwareAvailable: true,
            brightRoom: true, focus: false, foreground: false)
        XCTAssertFalse(completion.light)
        XCTAssertTrue(completion.sound)
        XCTAssertTrue(completion.haptic)
        let approval = DeliveryDecision.evaluate(profile: profile, kind: .approval, hardwareAvailable: true,
            brightRoom: true, focus: false, foreground: true)
        XCTAssertFalse(approval.light)
        XCTAssertTrue(approval.haptic)
        XCTAssertTrue(approval.sound)
    }

    func testFocusAndForegroundHaveDifferentEffectsAndMissingKeyboardKeepsOtherChannels() {
        let profile = SignalProfile(sound: true)
        let focus = DeliveryDecision.evaluate(profile: profile, kind: .approval, hardwareAvailable: true,
            brightRoom: false, focus: true, foreground: false)
        XCTAssertTrue(focus.light)
        XCTAssertFalse(focus.sound)
        XCTAssertFalse(focus.haptic)
        let foreground = DeliveryDecision.evaluate(profile: profile, kind: .success, hardwareAvailable: false,
            brightRoom: false, focus: false, foreground: true)
        XCTAssertFalse(foreground.light)
        XCTAssertFalse(foreground.sound)
        XCTAssertTrue(foreground.haptic)
        XCTAssertTrue(foreground.reasons.contains("Keyboard backlight unavailable."))
    }

    func testProfileAndOldHistoryCompatibility() throws {
        let profile = SignalProfile(pattern: .singlePulse, light: false, sound: true, hapticDuration: 0.14, intensity: 0.5)
        XCTAssertEqual(try JSONDecoder().decode(SignalProfile.self, from: JSONEncoder().encode(profile)), profile)
        XCTAssertEqual(SignalProfile.key(agent: .pi, kind: .ended), SignalProfile.key(agent: .pi, kind: .success))
        let old = CompletionRecord(kind: .success, source: .process, detail: "Codex ended")
        let data = try JSONEncoder().encode(old)
        XCTAssertNil(try JSONDecoder().decode(CompletionRecord.self, from: data).deliveryNote)
    }

    private func snapshot(pid: Int32, ancestors: [Int32]) -> ProcessSessionSnapshot {
        ProcessSessionSnapshot(session: ActivitySession(agent: .codex, processID: pid, birth: UInt64(pid),
            project: "project-\(pid)", source: .process), ancestors: ancestors)
    }
}

private struct EventFixture {
    let directory: URL
    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("codexwave-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    func remove() { try? FileManager.default.removeItem(at: directory) }
    func emit(_ type: String) throws -> CodexNotifyEvent {
        let pid = ProcessInfo.processInfo.processIdentifier
        let json = "{\"type\":\"\(type)\",\"agent\":\"claude\",\"pid\":\(pid),\"cwd\":\"/private/project\"}"
        XCTAssertTrue(try SignalEmitter.emit(json: json, directory: directory))
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("notify-") }
        let events = try urls.map { url -> CodexNotifyEvent in
            defer { try? FileManager.default.removeItem(at: url) }
            return try XCTUnwrap(CodexNotifyEvent.parse(json: String(contentsOf: url)))
        }
        return try XCTUnwrap(events.max { ($0.occurredAt ?? .distantPast) < ($1.occurredAt ?? .distantPast) })
    }
}
