import CodexWaveCore
import Foundation

/// Time source adapters sleep against. Tests inject a clock that records and
/// skips the waits.
public protocol AsyncClock: Sendable {
    var now: Date { get }
    func sleep(for interval: TimeInterval) async throws
}

public struct SystemClock: AsyncClock {
    public init() {}
    public var now: Date { Date() }
    public func sleep(for interval: TimeInterval) async throws {
        guard interval > 0 else { return }
        try await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
    }
}

/// Exponential backoff with jitter. The base doubles from `initial` and is
/// capped at `maximum` before jitter of ±`jitter` is applied.
public struct BackoffPolicy: Equatable, Sendable {
    public var initial: TimeInterval
    public var maximum: TimeInterval
    public var multiplier: Double
    public var jitter: Double

    public init(initial: TimeInterval = 1, maximum: TimeInterval = 30, multiplier: Double = 2, jitter: Double = 0.2) {
        self.initial = initial
        self.maximum = maximum
        self.multiplier = multiplier
        self.jitter = jitter
    }

    /// `unit` is a uniform random value in `[0, 1)`.
    public func delay(attempt: Int, unit: Double) -> TimeInterval {
        let exponent = Double(max(0, min(attempt, 30)))
        let base = min(maximum, initial * pow(multiplier, exponent))
        let clamped = min(max(unit, 0), 1)
        return base * (1 + jitter * (clamped * 2 - 1))
    }

    public func bounds(attempt: Int) -> ClosedRange<TimeInterval> {
        delay(attempt: attempt, unit: 0)...delay(attempt: attempt, unit: 1)
    }
}

/// Handle a session body uses to report that its transport is up.
@MainActor
public final class ConnectionLink {
    /// True until the supervisor has seen one successful connection.
    public let isFirstConnect: Bool
    public private(set) var isConnected = false
    private weak var supervisor: ConnectionSupervisor?

    init(isFirstConnect: Bool, supervisor: ConnectionSupervisor) {
        self.isFirstConnect = isFirstConnect
        self.supervisor = supervisor
    }

    /// Call once the connection is established and the snapshot was delivered.
    public func markConnected() {
        guard !isConnected else { return }
        isConnected = true
        supervisor?.linkDidConnect()
    }
}

/// Generic reconnect loop: run a session; when it ends or fails, report the
/// loss (if it had connected), wait with backoff, and try again until stopped.
@MainActor
public final class ConnectionSupervisor {
    public enum State: Equatable, Sendable {
        case idle
        case connecting
        case connected(since: Date)
        case waitingToRetry(after: TimeInterval)
        case stopped
    }

    public typealias Session = @MainActor (ConnectionLink) async throws -> Void

    public private(set) var state: State = .idle {
        didSet { if state != oldValue { onStateChange?(state) } }
    }
    public var onStateChange: ((State) -> Void)?
    /// Fired when a connection that had been established drops.
    public var onConnectionLost: (() -> Void)?
    public private(set) var attempt = 0
    public private(set) var hasConnectedBefore = false
    public private(set) var connectionLossCount = 0
    public var isRunning: Bool { task != nil }
    public var isFirstConnect: Bool { !hasConnectedBefore }

    private let clock: AsyncClock
    private let policy: BackoffPolicy
    private let random: @Sendable () -> Double
    private var task: Task<Void, Never>?
    private var generation = 0

    public init(clock: AsyncClock = SystemClock(), policy: BackoffPolicy = BackoffPolicy(),
                random: @escaping @Sendable () -> Double = { Double.random(in: 0..<1) }) {
        self.clock = clock
        self.policy = policy
        self.random = random
    }

    public func start(session: @escaping Session) {
        guard task == nil else { return }
        generation += 1
        let current = generation
        task = Task { @MainActor [weak self] in
            await self?.run(session, generation: current)
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
        state = .stopped
    }

    fileprivate func linkDidConnect() {
        hasConnectedBefore = true
        attempt = 0
        state = .connected(since: clock.now)
    }

    private func run(_ session: Session, generation current: Int) async {
        while !Task.isCancelled {
            let link = ConnectionLink(isFirstConnect: !hasConnectedBefore, supervisor: self)
            state = .connecting
            do {
                try await session(link)
            } catch is CancellationError {
                break
            } catch {
                // Reasons stay inside the adapter; the supervisor only schedules.
            }
            if Task.isCancelled { break }
            if link.isConnected {
                connectionLossCount += 1
                onConnectionLost?()
            }
            let delay = policy.delay(attempt: attempt, unit: random())
            attempt += 1
            state = .waitingToRetry(after: delay)
            do {
                try await clock.sleep(for: delay)
            } catch {
                break
            }
        }
        // A newer start() owns `task` now; only the loop that was started last may clear it.
        guard current == generation else { return }
        task = nil
        state = .stopped
    }
}

/// Decides which items of a (re)connect snapshot may still signal. Results that
/// predate the first connection are history and never ring; a pending approval
/// is live and always does; everything that happened during a reconnect gap is
/// news and signals once.
public enum SnapshotReplayMarking {
    public static func mark(_ events: [CodexNotifyEvent], firstConnect: Bool) -> [CodexNotifyEvent] {
        events.map { event in
            var copy = event
            if event.state == .waitingApproval {
                copy.replayed = false
            } else if event.state.isTerminal, firstConnect {
                copy.replayed = true
            }
            return copy
        }
    }
}
