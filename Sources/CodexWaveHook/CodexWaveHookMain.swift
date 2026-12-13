import Foundation
import CodexWaveCore
import Darwin

@main
enum CodexWaveHookMain {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if args.first == "--help" || args.isEmpty {
            print("""
            Usage: codexwave-hook event --source <integration> [--event <Name>] < hook-json
                   codexwave-hook --claude < hook-json
                   codexwave-hook '<event-json>'
            Receives coding-agent lifecycle events for CodexWave. Only metadata reaches disk.
            """)
            return
        }
        if args.first == "event" {
            runEvent(Array(args.dropFirst()))
            return
        }
        if args.first == "--claude" {
            // Legacy entry point written by earlier installs; same translator, same privacy rules.
            runEvent(["--source", "claude"])
            return
        }
        if let json = args.last { _ = try? SignalEmitter.emit(json: json) }
    }

    private static func runEvent(_ options: [String]) {
        var source: IntegrationID?
        var eventName: String?
        var index = 0
        while index < options.count {
            switch options[index] {
            case "--source" where index + 1 < options.count:
                source = IntegrationID(rawValue: options[index + 1].lowercased())
                index += 2
            case "--event" where index + 1 < options.count:
                eventName = options[index + 1]
                index += 2
            default:
                index += 1
            }
        }
        guard let source else { return }
        // The terminal reads .cursor/hooks.json too. Its native hook reports the session.
        if source == .cursor, ProcessInfo.processInfo.environment["GROK_HOOK_EVENT"] != nil { return }
        // Hook commands run beneath the agent; anchor the event to that process.
        let pid = ProcessIdentity.agentAncestor(for: source, processID: getpid()) ?? getppid()
        guard let data = try? EventMailbox.readInput(from: .standardInput),
              let input = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let context = HookContext(source: source, processID: pid, eventName: eventName)
        guard let raw = HookTranslators.translate(source: source, input: input, context: context) else { return }
        _ = try? SignalEmitter.emit(raw: raw)
    }
}
