import Foundation
import CodexWaveCore
import Darwin

private var commandChild: pid_t = 0
private func forwardSignal(_ signalNumber: Int32) {
    if commandChild > 0 { Darwin.kill(commandChild, signalNumber) }
}

@main
enum CodexWaveHookMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "run" {
            exit(run(Array(args.dropFirst())))
        }
        if args.first == "--help" || args.isEmpty {
            print("Usage: codexwave run -- <command> [arguments…]\nRuns a command with its original input/output and exit status. CodexWave records only the project folder and result.")
            return
        }
        if args.first == "--claude" {
            guard let pid = ProcessIdentity.claudeAncestor(processID: getpid()) else { return }
            // No transcript or tool text is persisted or printed.
            guard let data = try? EventMailbox.readInput(from: .standardInput),
                  let input = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let json = ClaudeLifecycleHook.translatedPayload(input, processID: pid) else { return }
            _ = try? SignalEmitter.emit(json: json)
            return
        }
        if let json = args.last { _ = try? SignalEmitter.emit(json: json) }
    }

    private static func run(_ incoming: [String]) -> Int32 {
        let args = incoming.first == "--" ? Array(incoming.dropFirst()) : incoming
        guard let executable = args.first, !executable.isEmpty else {
            fputs("Usage: codexwave run -- <command> [arguments…]\n", stderr)
            return 64
        }
        launchBundledAppIfNeeded()
        var cargs = args.map { strdup($0) } + [nil]
        defer { cargs.forEach { free($0) } }
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for sig in [SIGINT, SIGTERM, SIGHUP, SIGQUIT] { sigaddset(&defaults, sig) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var mask = sigset_t()
        sigemptyset(&mask)
        posix_spawnattr_setsigmask(&attributes, &mask)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK))
        for sig in [SIGINT, SIGTERM, SIGHUP, SIGQUIT] { signal(sig, forwardSignal) }
        var environment = ProcessInfo.processInfo.environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { environment.forEach { free($0) } }
        let result = posix_spawnp(&commandChild, executable, nil, &attributes, &cargs, &environment)
        guard result == 0 else {
            fputs("codexwave: \(String(cString: strerror(result)))\n", stderr)
            emitCommand("codexwave-agent-failed")
            return result == ENOENT ? 127 : 126
        }
        emitCommand("codexwave-agent-start")
        var status: Int32 = 0
        while waitpid(commandChild, &status, 0) < 0 {
            if errno != EINTR { emitCommand("codexwave-agent-failed"); return 1 }
        }
        commandChild = 0
        let signalNumber = status & 0x7f
        let code = signalNumber == 0 ? (status >> 8) & 0xff : 128 + signalNumber
        emitCommand(code == 0 ? "codexwave-agent-complete" : "codexwave-agent-failed")
        return code
    }

    private static func launchBundledAppIfNeeded() {
        let path = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().path
        guard let range = path.range(of: ".app/Contents/MacOS/") else { return }
        let bundlePath = String(path[..<range.lowerBound]) + ".app"
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        launcher.arguments = ["-g", bundlePath]
        launcher.standardOutput = FileHandle.nullDevice
        launcher.standardError = FileHandle.nullDevice
        try? launcher.run()
    }

    private static func emitCommand(_ type: String) {
        let object: [String: Any] = ["type": type, "agent": "command", "pid": getpid(),
                                     "cwd": FileManager.default.currentDirectoryPath]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let json = String(data: data, encoding: .utf8) else { return }
        _ = try? SignalEmitter.emit(json: json)
    }
}
