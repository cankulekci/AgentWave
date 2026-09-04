import Foundation

public enum WatchedAgent: String, CaseIterable, Codable, Identifiable, Sendable {
    case codex
    case pi
    case omp
    case claude
    case antigravity
    case grok
    case cursor
    case opencode

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .pi: return "Pi"
        case .omp: return "OMP"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        case .grok: return "Grok"
        case .cursor: return "Cursor"
        case .opencode: return "OpenCode"
        }
    }

    public var settingsLabel: String {
        switch self {
        case .antigravity: return "Antigravity (agy)"
        case .cursor: return "Cursor Agent"
        default: return displayName
        }
    }

    /// `agy` is often a long-lived daemon, so it stays off until the user opts in.
    public static var defaultEnabled: Set<WatchedAgent> {
        Set(allCases.filter { $0 != .antigravity })
    }

    public var executableNames: Set<String> {
        switch self {
        case .codex: return ["codex"]
        case .pi: return ["pi"]
        case .omp: return ["omp"]
        case .claude: return ["claude"]
        case .antigravity: return ["agy", "antigravity"]
        case .grok: return ["grok"]
        case .cursor: return ["cursor-agent"]
        case .opencode: return ["opencode"]
        }
    }

    public var packageHints: [String] {
        switch self {
        case .codex: return ["@openai/codex"]
        case .pi: return ["@earendil-works/pi-coding-agent"]
        case .omp: return ["@oh-my-pi"]
        case .claude: return ["@anthropic-ai/claude-code"]
        case .antigravity: return []
        case .grok: return []
        case .cursor: return []
        case .opencode: return ["@opencode-ai/opencode", "opencode-ai"]
        }
    }
}

public enum AgentProcessMatcher {
    private static let wrappers: Set<String> = [
        "node", "nodejs", "bun", "deno", "npx", "pnpm", "yarn", "python", "python3"
    ]

    private static let allExecutables: Set<String> = {
        var names = Set<String>()
        for agent in WatchedAgent.allCases {
            names.formUnion(agent.executableNames)
        }
        return names
    }()

    public static func matches(path: String, arguments: [String], enabled: Set<WatchedAgent> = Set(WatchedAgent.allCases)) -> Bool {
        matchedAgent(path: path, arguments: arguments, enabled: enabled) != nil
    }

    public static func matchedAgent(
        path: String,
        arguments: [String],
        enabled: Set<WatchedAgent> = Set(WatchedAgent.allCases)
    ) -> WatchedAgent? {
        if path.contains("/CodexWave.app/") {
            return nil
        }
        if path.contains(".app/Contents") {
            return nil
        }

        let basename = URL(fileURLWithPath: path).lastPathComponent
        if basename == "CodexWave" {
            return nil
        }

        if let agent = agent(forExecutable: basename) {
            return enabled.contains(agent) ? agent : nil
        }

        // `cursor` is the editor launcher — only count the agent subcommand, not `cursor .`
        if basename == "cursor", isCursorAgentInvocation(arguments) {
            return enabled.contains(.cursor) ? .cursor : nil
        }

        guard wrappers.contains(basename) else {
            return nil
        }

        for argument in arguments {
            let last = URL(fileURLWithPath: argument).lastPathComponent
            if let agent = agent(forExecutable: last), enabled.contains(agent) {
                return agent
            }
            if let agent = agent(forPackageHint: argument), enabled.contains(agent) {
                return agent
            }
        }
        return nil
    }

    private static func isCursorAgentInvocation(_ arguments: [String]) -> Bool {
        arguments.contains { arg in
            let value = arg.lowercased()
            return value == "agent" || value == "cursor-agent" || value.hasPrefix("agent-")
        }
    }

    private static func agent(forExecutable name: String) -> WatchedAgent? {
        guard allExecutables.contains(name) else { return nil }
        return WatchedAgent.allCases.first { $0.executableNames.contains(name) }
    }

    private static func agent(forPackageHint argument: String) -> WatchedAgent? {
        for agent in WatchedAgent.allCases {
            for hint in agent.packageHints {
                if argument == hint || argument.contains(hint) {
                    return agent
                }
            }
        }
        return nil
    }
}
