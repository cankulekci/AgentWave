import CodexWaveCore
import Foundation

/// Paseo events arrive through the mailbox plugin; this adapter only reports
/// health. `.notInstalled` without a `~/.paseo` directory, `.installed` once
/// the CodexWave plugin directory exists, `.connected` while a `paseo` process runs.
@MainActor
public final class PaseoAdapter: IntegrationAdapter {
    nonisolated public static var defaultPaseoDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".paseo")
    }
    nonisolated public static var defaultPluginDirectory: URL {
        defaultPaseoDirectory.appendingPathComponent("plugins/codexwave")
    }
    nonisolated public static let pgrep = URL(fileURLWithPath: "/usr/bin/pgrep")

    public struct Configuration {
        public var paseoDirectory: URL
        public var pluginDirectory: URL
        public var runner: CommandRunning
        public var pgrep: URL
        public var clock: AsyncClock
        public var interval: TimeInterval
        public var fileManager: FileManager

        public init(paseoDirectory: URL = PaseoAdapter.defaultPaseoDirectory,
                    pluginDirectory: URL = PaseoAdapter.defaultPluginDirectory,
                    runner: CommandRunning = CommandRunner(),
                    pgrep: URL = PaseoAdapter.pgrep,
                    clock: AsyncClock = SystemClock(),
                    interval: TimeInterval = 5,
                    fileManager: FileManager = .default) {
            self.paseoDirectory = paseoDirectory
            self.pluginDirectory = pluginDirectory
            self.runner = runner
            self.pgrep = pgrep
            self.clock = clock
            self.interval = interval
            self.fileManager = fileManager
        }
    }

    public let id = IntegrationID.paseo
    public private(set) var health: AdapterHealth = .notInstalled {
        didSet { if health != oldValue { onHealth?(health) } }
    }
    public var onEvent: ((CodexNotifyEvent) -> Void)?
    public var onSnapshot: (([CodexNotifyEvent]) -> Void)?
    public var onConnectionLost: (() -> Void)?
    public var onHealth: ((AdapterHealth) -> Void)?

    private let configuration: Configuration
    private var task: Task<Void, Never>?
    private var connectedSince: Date?

    public init(configuration: Configuration = Configuration()) {
        self.configuration = configuration
    }

    public func probe() async -> AdapterHealth {
        let next = await evaluate()
        health = next
        return next
    }

    public func start() {
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while let self, !Task.isCancelled {
                _ = await self.probe()
                do { try await self.configuration.clock.sleep(for: self.configuration.interval) } catch { break }
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
    }

    public func perform(_ action: SetupAction) async -> Result<Void, Error> {
        switch action {
        case .connect: start(); return .success(())
        case .disconnect: stop(); return .success(())
        case .pair, .forget: return .failure(AdapterError.unsupportedAction)
        }
    }

    private func evaluate() async -> AdapterHealth {
        let fm = configuration.fileManager
        var isDirectory: ObjCBool = false
        let pluginInstalled = fm.fileExists(atPath: configuration.pluginDirectory.path, isDirectory: &isDirectory) && isDirectory.boolValue
        let paseoPresent = fm.fileExists(atPath: configuration.paseoDirectory.path)
        guard pluginInstalled || paseoPresent else {
            connectedSince = nil
            return .notInstalled
        }
        if await isDaemonRunning() {
            if connectedSince == nil { connectedSince = configuration.clock.now }
            return .connected(since: connectedSince ?? configuration.clock.now)
        }
        connectedSince = nil
        return pluginInstalled ? .installed : .notInstalled
    }

    private func isDaemonRunning() async -> Bool {
        guard let output = try? await configuration.runner.run(configuration.pgrep, arguments: ["-x", "paseo"], timeout: 1.5) else {
            return false
        }
        return output.exitStatus == 0 && !output.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
