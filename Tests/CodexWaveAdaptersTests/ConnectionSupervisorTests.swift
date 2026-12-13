import CodexWaveCore
import CodexWaveTestSupport
import XCTest
@testable import CodexWaveAdapters

@MainActor
final class ConnectionSupervisorTests: XCTestCase {
    func testBackoffGrowsFromOneToThirtySecondsWithJitter() async throws {
        let clock = TestClock()
        let units: [Double] = [0, 1, 0.5, 0.25, 0.75, 0, 1, 0.5]
        let counter = Counter()
        let policy = BackoffPolicy()
        let supervisor = ConnectionSupervisor(clock: clock, policy: policy) { units[counter.next() % units.count] }
        supervisor.start { _ in throw AdapterError.notConnected }
        try await eventually { clock.sleeps.count >= 8 }
        supervisor.stop()

        let sleeps = Array(clock.sleeps.prefix(8))
        let bases: [TimeInterval] = [1, 2, 4, 8, 16, 30, 30, 30]
        for (index, sleep) in sleeps.enumerated() {
            XCTAssertTrue(policy.bounds(attempt: index).contains(sleep), "attempt \(index): \(sleep)")
            XCTAssertGreaterThanOrEqual(sleep, bases[index] * 0.8 - 0.0001)
            XCTAssertLessThanOrEqual(sleep, bases[index] * 1.2 + 0.0001)
        }
        XCTAssertEqual(sleeps[0], 0.8, accuracy: 0.0001)
        XCTAssertEqual(sleeps[1], 2.4, accuracy: 0.0001)
        XCTAssertEqual(sleeps[5], 24, accuracy: 0.0001)
        XCTAssertEqual(sleeps[6], 36, accuracy: 0.0001)
        XCTAssertEqual(policy.bounds(attempt: 40), 24...36)
    }

    func testReconnectReportsLossResetsBackoffAndFlagsOnlyTheFirstConnect() async throws {
        let clock = TestClock()
        let supervisor = ConnectionSupervisor(clock: clock, policy: BackoffPolicy()) { 0.5 }
        var losses = 0
        supervisor.onConnectionLost = { losses += 1 }
        var firstConnectFlags: [Bool] = []
        var attempts = 0
        supervisor.start { link in
            attempts += 1
            firstConnectFlags.append(link.isFirstConnect)
            link.markConnected()
            if attempts < 3 { throw LocalHTTPError.streamClosed }
            try await Task.sleep(nanoseconds: 60_000_000_000)
        }
        try await eventually { attempts == 3 }
        XCTAssertEqual(losses, 2)
        XCTAssertEqual(firstConnectFlags, [true, false, false])
        XCTAssertEqual(clock.sleeps.count, 2)
        // Every retry followed a connected session, so the backoff restarted at 1 s.
        for sleep in clock.sleeps { XCTAssertEqual(sleep, 1, accuracy: 0.0001) }
        XCTAssertTrue(supervisor.isRunning)
        if case .connected = supervisor.state {} else { XCTFail("expected connected, got \(supervisor.state)") }
        supervisor.stop()
        try await eventually { supervisor.state == .stopped }
        XCTAssertFalse(supervisor.isRunning)
    }

    func testStopCancelsAPendingRetry() async throws {
        let clock = TestClock(autoAdvance: false)
        let supervisor = ConnectionSupervisor(clock: clock, policy: BackoffPolicy()) { 0.5 }
        var states: [ConnectionSupervisor.State] = []
        supervisor.onStateChange = { states.append($0) }
        var runs = 0
        supervisor.start { _ in
            runs += 1
            throw AdapterError.notConnected
        }
        try await eventually { clock.pendingSleepCount == 1 }
        XCTAssertEqual(runs, 1)
        supervisor.stop()
        try await eventually { clock.pendingSleepCount == 0 }
        try await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(runs, 1, "no retry after stop")
        XCTAssertEqual(states.last, .stopped)
        XCTAssertFalse(supervisor.isRunning)
        // Starting again is allowed and runs a fresh attempt.
        supervisor.start { _ in
            runs += 1
            throw AdapterError.notConnected
        }
        try await eventually { runs == 2 }
        supervisor.stop()
    }

    func testStartIsIdempotent() async throws {
        let clock = TestClock(autoAdvance: false)
        let supervisor = ConnectionSupervisor(clock: clock)
        var runs = 0
        let body: ConnectionSupervisor.Session = { _ in
            runs += 1
            throw AdapterError.notConnected
        }
        supervisor.start(session: body)
        supervisor.start(session: body)
        try await eventually { clock.pendingSleepCount == 1 }
        XCTAssertEqual(runs, 1)
        supervisor.stop()
    }

    func testSnapshotMarkingReplaysOldResultsButNeverApprovals() throws {
        let salt = try TemporarySalt()
        let factory = HostEventFactory(integration: .orca, hasher: salt.hasher)
        let events = [
            factory.make(state: .completed, rawInstance: "i", rawSession: "a"),
            factory.make(state: .waitingApproval, rawInstance: "i", rawSession: "b", replayed: true),
            factory.make(state: .running, rawInstance: "i", rawSession: "c"),
            factory.make(state: .ended, rawInstance: "i", rawSession: "d")
        ]
        let first = SnapshotReplayMarking.mark(events, firstConnect: true)
        XCTAssertEqual(first.map(\.replayed), [true, false, false, true])
        let later = SnapshotReplayMarking.mark(events, firstConnect: false)
        XCTAssertEqual(later.map(\.replayed), [false, false, false, false])
        XCTAssertEqual(first.map(\.source), Array(repeating: SignalSource.host, count: 4))
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int {
        lock.lock(); defer { lock.unlock() }
        defer { value += 1 }
        return value
    }
}
