import Foundation

public struct CommandOutput: Equatable, Sendable {
    public var exitStatus: Int32
    public var standardOutput: Data

    public init(exitStatus: Int32, standardOutput: Data) {
        self.exitStatus = exitStatus
        self.standardOutput = standardOutput
    }

    public init(exitStatus: Int32 = 0, text: String) {
        self.init(exitStatus: exitStatus, standardOutput: Data(text.utf8))
    }

    public var text: String { String(decoding: standardOutput, as: UTF8.self) }
}

public enum CommandRunnerError: Error, Equatable, Sendable, LocalizedError {
    case executableMissing
    case launchFailed
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .executableMissing: return "the command is not installed"
        case .launchFailed: return "the command could not be started"
        case .timedOut: return "the command did not finish in time"
        }
    }
}

/// Runs a local executable by absolute path. Never consults PATH.
public protocol CommandRunning: Sendable {
    func run(_ executable: URL, arguments: [String], timeout: TimeInterval) async throws -> CommandOutput
}

public extension CommandRunning {
    func run(_ executable: URL, arguments: [String]) async throws -> CommandOutput {
        try await run(executable, arguments: arguments, timeout: CommandRunner.defaultTimeout)
    }
}

public struct CommandRunner: CommandRunning {
    public static let defaultTimeout: TimeInterval = 1.5

    public init() {}

    public func run(_ executable: URL, arguments: [String], timeout: TimeInterval) async throws -> CommandOutput {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw CommandRunnerError.executableMissing }
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        let handle = pipe.fileHandleForReading
        // Drain concurrently so a chatty command cannot deadlock on a full pipe.
        let reader = Task.detached(priority: .utility) { handle.readDataToEndOfFile() }
        do {
            try process.run()
        } catch {
            reader.cancel()
            try? handle.close()
            throw CommandRunnerError.launchFailed
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning {
            if Date() >= deadline {
                process.terminate()
                try? await Task.sleep(nanoseconds: 50_000_000)
                if process.isRunning { kill(process.processIdentifier, SIGKILL) }
                _ = await reader.value
                throw CommandRunnerError.timedOut
            }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        let output = await reader.value
        return CommandOutput(exitStatus: process.terminationStatus, standardOutput: output)
    }
}
