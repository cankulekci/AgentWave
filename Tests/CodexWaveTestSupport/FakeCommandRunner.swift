import CodexWaveAdapters
import Foundation

public typealias InMemorySecretStore = CodexWaveAdapters.InMemorySecretStore

/// Scripted command runner. Tracks arguments and how many runs overlapped.
public final class FakeCommandRunner: CommandRunning, @unchecked Sendable {
    public typealias Handler = @Sendable ([String]) async throws -> CommandOutput

    private let lock = NSLock()
    private var handler: Handler
    private var recorded: [[String]] = []
    private var active = 0
    private var peak = 0
    private var executables: [URL] = []
    /// Simulated run time, so overlap would be observable.
    public var latency: TimeInterval = 0

    public init(handler: @escaping Handler = { _ in CommandOutput(text: "{}") }) {
        self.handler = handler
    }

    /// Replays outputs in order; the last one repeats.
    public convenience init(outputs: [CommandOutput]) {
        let lock = NSLock()
        var queue = outputs
        self.init { _ in
            lock.lock(); defer { lock.unlock() }
            guard !queue.isEmpty else { return CommandOutput(text: "{}") }
            return queue.count == 1 ? queue[0] : queue.removeFirst()
        }
    }

    public func setHandler(_ handler: @escaping Handler) {
        lock.lock(); defer { lock.unlock() }
        self.handler = handler
    }

    public var calls: [[String]] {
        lock.lock(); defer { lock.unlock() }
        return recorded
    }

    public var executablesUsed: [URL] {
        lock.lock(); defer { lock.unlock() }
        return executables
    }

    public var maxConcurrency: Int {
        lock.lock(); defer { lock.unlock() }
        return peak
    }

    public func run(_ executable: URL, arguments: [String], timeout: TimeInterval) async throws -> CommandOutput {
        lock.lock()
        recorded.append(arguments)
        executables.append(executable)
        active += 1
        peak = max(peak, active)
        let current = handler
        lock.unlock()
        defer {
            lock.lock()
            active -= 1
            lock.unlock()
        }
        if latency > 0 { try await Task.sleep(nanoseconds: UInt64(latency * 1_000_000_000)) }
        return try await current(arguments)
    }
}
