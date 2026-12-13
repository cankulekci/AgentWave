import CodexWaveAdapters
import Foundation

/// Records every sleep. In auto-advance mode a sleep returns at once and moves
/// `now`; otherwise it suspends until `advance(by:)` reaches its deadline or the
/// task is cancelled.
public final class TestClock: AsyncClock, @unchecked Sendable {
    private struct Waiter {
        let id: UUID
        let deadline: Date
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var current: Date
    private var recorded: [TimeInterval] = []
    private var waiters: [Waiter] = []
    private var cancelled: Set<UUID> = []
    public let autoAdvance: Bool
    public var onSleep: (@Sendable (TimeInterval) -> Void)?

    public init(now: Date = Date(timeIntervalSince1970: 1_700_000_000), autoAdvance: Bool = true) {
        current = now
        self.autoAdvance = autoAdvance
    }

    public var now: Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    public var sleeps: [TimeInterval] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    public var pendingSleepCount: Int {
        lock.lock(); defer { lock.unlock() }
        return waiters.count
    }

    public func sleep(for interval: TimeInterval) async throws {
        lock.lock()
        recorded.append(interval)
        lock.unlock()
        onSleep?(interval)
        if autoAdvance {
            lock.lock()
            current = current.addingTimeInterval(interval)
            lock.unlock()
            await Task.yield()
            try Task.checkCancellation()
            return
        }
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                if cancelled.remove(id) != nil {
                    lock.unlock()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                waiters.append(Waiter(id: id, deadline: current.addingTimeInterval(interval), continuation: continuation))
                lock.unlock()
            }
        } onCancel: {
            lock.lock()
            if let index = waiters.firstIndex(where: { $0.id == id }) {
                let waiter = waiters.remove(at: index)
                lock.unlock()
                waiter.continuation.resume(throwing: CancellationError())
            } else {
                cancelled.insert(id)
                lock.unlock()
            }
        }
    }

    /// Moves time forward and wakes every sleeper whose deadline has passed.
    public func advance(by interval: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(interval)
        let due = waiters.filter { $0.deadline <= current }
        waiters.removeAll { $0.deadline <= current }
        lock.unlock()
        due.forEach { $0.continuation.resume() }
    }
}

/// Polls a condition on the main actor until it holds or the timeout passes.
@MainActor
public func eventually(timeout: TimeInterval = 5, _ condition: @escaping @MainActor () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() >= deadline { throw TestSupportError.timedOut }
        try await Task.sleep(nanoseconds: 10_000_000)
    }
}

public enum TestSupportError: Error {
    case timedOut
    case listenerFailed
}
