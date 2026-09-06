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
    case command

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
        case .command: return "Command"
        }
    }

    public var settingsLabel: String {
        switch self {
        case .antigravity: return "Antigravity (agy)"
        case .cursor: return "Cursor Agent"
        default: return displayName
        }
    }

    /// Pi reports exact activity through its lifecycle extension, so its
    /// long-lived TUI process must never participate in process matching.
    public var usesLifecycleSignals: Bool {
        self == .pi || self == .claude || self == .command
    }

    public static var defaultEnabled: Set<WatchedAgent> {
        Set(allCases)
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
        case .opencode: return ["opencode", "opencode2"]
        case .command: return []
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
        case .command: return []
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

        if let agent = agent(forExecutable: basename),
           agent != .pi && agent != .command,
           enabled.contains(agent) {
            let invocation = argumentsAfterLeadingLauncher(arguments, agent: agent)
            return isOneShotInvocation(agent: agent, arguments: invocation) ? agent : nil
        }

        // `cursor` is also the editor launcher. Only a headless agent
        // subcommand is process-bound work; `cursor .` and the interactive
        // agent TUI are deliberately ignored.
        if basename == "cursor",
           enabled.contains(.cursor),
           let invocation = cursorAgentArguments(arguments),
           isOneShotInvocation(agent: .cursor, arguments: invocation) {
            return .cursor
        }

        guard wrappers.contains(basename) else {
            return nil
        }
        guard let (agent, invocation) = wrappedAgentInvocation(
            wrapper: basename,
            arguments: arguments
        ),
        agent != .pi && agent != .command,
        enabled.contains(agent),
        isOneShotInvocation(agent: agent, arguments: invocation) else {
            return nil
        }
        return agent
    }

    /// Process lifetime is truthful only when the CLI itself promises to exit
    /// after the run. Bare interactive TUIs can remain open indefinitely and
    /// are never treated as active work.
    private static func isOneShotInvocation(agent: WatchedAgent, arguments: [String]) -> Bool {
        let values = argumentsBeforeOptionTerminator(arguments)
        switch agent {
        case .codex:
            guard let command = codexCommand(in: values) else { return false }
            return command == "exec" || command == "e" || command == "review"
        case .pi, .command:
            return false
        case .omp:
            let command = ompCommand(in: values)
            if command == "commit" { return true }
            guard command == "launch" else { return false }
            let persistentTransport = hasOption("--mode", value: "rpc", in: values)
                || hasOption("--mode", value: "rpc-ui", in: values)
                || hasOption("--mode", value: "acp", in: values)
            guard !persistentTransport else { return false }
            return hasFlag("-p", "--print", in: values)
        case .claude:
            let command = claudeCommand(in: values)
            if command == "ultrareview" { return true }
            guard command != "persistent" else { return false }
            let printRun = hasFlag("-p", "--print", in: values)
                && !hasOption("--input-format", value: "stream-json", in: values)
            return printRun
        case .cursor:
            return cursorCommand(in: values) == "agent"
                && hasFlag("-p", "--print", in: values)
        case .antigravity:
            return antigravityCommand(in: values) == "run"
                && hasFlag("-p", "--print", "--prompt", in: values)
                && !hasOption("--input-format", value: "stream-json", in: values)
        case .grok:
            return grokCommand(in: values) == nil
                && hasFlag("-p", "--single", "--prompt-file", "--prompt-json", in: values)
        case .opencode:
            return opencodeCommand(in: values) == "run"
                && !hasFlag("-i", "--interactive", in: values)
                && !hasFlag("--wizard", in: values)
        }
    }

    /// Anything after `--` is prompt/input text rather than a CLI option. A
    /// prompt that happens to contain `--print` must not turn an interactive
    /// session into a process-bound run.
    private static func argumentsBeforeOptionTerminator(_ arguments: [String]) -> [String] {
        guard let terminator = arguments.firstIndex(of: "--") else { return arguments }
        return Array(arguments[..<terminator])
    }

    /// Codex permits global options before its subcommand. Walk only the
    /// options whose shape is known; an unfamiliar option is treated
    /// conservatively as interactive instead of risking a false active state.
    private static func codexCommand(in arguments: [String]) -> String? {
        let valueOptions: Set<String> = [
            "-c", "--config", "--enable", "--disable", "--remote",
            "--remote-auth-token-env", "-m", "--model", "--local-provider",
            "-p", "--profile", "-s", "--sandbox", "-C", "--cd", "-i", "--image",
            "--add-dir", "-a", "--ask-for-approval"
        ]
        let switches: Set<String> = [
            "--strict-config", "--oss", "--dangerously-bypass-approvals-and-sandbox",
            "--dangerously-bypass-hook-trust", "--search", "--no-alt-screen",
            "-h", "--help", "-V", "--version"
        ]

        var index = 0
        while index < arguments.count {
            let token = arguments[index]
            let assignmentOption = token.split(separator: "=", maxSplits: 1).first.map(String.init) ?? token
            let attachedShortOption = valueOptions.first {
                $0.hasPrefix("-")
                    && !$0.hasPrefix("--")
                    && token.count > $0.count
                    && token.hasPrefix($0)
            }
            let option = valueOptions.contains(assignmentOption)
                ? assignmentOption
                : attachedShortOption

            if let option {
                if token.contains("=") || isShortOptionWithAttachedValue(token, option: option) {
                    index += 1
                } else {
                    guard index + 1 < arguments.count else { return nil }
                    index += 2
                }
                continue
            }
            if switches.contains(token) {
                index += 1
                continue
            }
            if token.hasPrefix("-") {
                return nil
            }
            return token
        }
        return nil
    }

    /// Both OpenCode generations accept global options before `run`. Consume
    /// only documented options; an unknown option stays idle rather than
    /// risking a false Running state for a TUI or background service.
    private static func opencodeCommand(in arguments: [String]) -> String? {
        let valueOptions: Set<String> = ["--log-level", "--server"]
        let switches: Set<String> = ["--print-logs", "--pure", "--standalone"]

        var index = 0
        while index < arguments.count {
            let token = arguments[index]
            let assignmentOption = token.split(separator: "=", maxSplits: 1).first.map(String.init) ?? token

            if valueOptions.contains(assignmentOption) {
                if token.contains("=") {
                    index += 1
                } else {
                    guard index + 1 < arguments.count else { return nil }
                    index += 2
                }
                continue
            }
            if switches.contains(token) {
                index += 1
                continue
            }
            if token.hasPrefix("-") {
                return nil
            }
            return token
        }
        return nil
    }

    /// Claude's `-p` reinterprets most command-looking first positionals as the
    /// print prompt. Daemon, attachment, and remote-control paths are parser
    /// exceptions that remain long-lived commands; ultrareview is explicitly
    /// one-shot. Daemon also permits two permission flags before the command.
    private static func claudeCommand(in arguments: [String]) -> String? {
        guard let first = arguments.first else { return nil }
        if first == "ultrareview" { return "ultrareview" }
        if ["daemon", "attach", "remote-control"].contains(first) {
            return "persistent"
        }
        if first == "--dangerously-skip-permissions"
            || first == "--allow-dangerously-skip-permissions" {
            return arguments.dropFirst().first == "daemon" ? "persistent" : nil
        }
        return nil
    }

    /// OMP can hoist a registered subcommand from behind launch-global flags.
    /// Mirror that resolution before looking at `--print`; otherwise persistent
    /// services such as `omp --print browser-relay` look like one-shot work.
    private static func ompCommand(in arguments: [String]) -> String {
        if let first = arguments.first,
           ["--help", "-h", "--version", "-v", "help"].contains(first) {
            return "meta"
        }

        let commands: Set<String> = [
            "launch", "acp", "auth-broker", "auth-gateway", "agents", "bench",
            "browser-relay", "cleanse", "commit", "completions", "__complete",
            "compress", "config", "dry-balance", "gc", "grep", "gallery", "git",
            "grievances", "images", "img", "if-bench", "install", "join", "models",
            "plugin", "ps", "say", "share", "setup", "shell", "read", "render",
            "ssh", "stats", "update", "usage", "tiny-models", "token", "ttsr",
            "worktree", "wt", "search", "q"
        ]
        let stringValueOptions: Set<String> = [
            "--cwd", "--config", "--add-dir", "--mode", "--fork", "--provider",
            "--model", "--smol", "--slow", "--plan", "--prewalk-into",
            "--plan-yolo-into", "--max-time", "--service-tier", "--api-key",
            "--system-prompt", "--append-system-prompt", "--provider-session-id",
            "--prompt-cache-key", "--session-dir", "--models", "--tools", "--thinking",
            "--export", "--hook", "--extension", "-e", "--trusted-extension",
            "--plugin-dir", "--skills", "--approval-mode"
        ]
        let optionalValueOptions: Set<String> = ["--resume", "-r", "--session"]
        let valuelessOptions: Set<String> = [
            "--help", "--version", "--allow-home", "--continue", "--from-claude",
            "--from-codex", "--no-session", "--no-tools", "--no-lsp", "--no-pty",
            "--hide-thinking", "--advisor", "--external-thinking", "--prewalk",
            "--no-prewalk", "--plan-yolo", "--print", "--print-thoughts",
            "--no-extensions", "--no-skills", "--no-rules", "--no-title",
            "--auto-approve", "--yolo", "-h", "-v", "-c", "-p"
        ]

        var index = 0
        while index < arguments.count {
            let token = arguments[index]
            if token == "--" { return "launch" }
            if !token.hasPrefix("-") {
                return commands.contains(token) ? token : "launch"
            }

            let option = token.split(separator: "=", maxSplits: 1).first.map(String.init) ?? token
            if token.contains("=") || valuelessOptions.contains(option) {
                index += 1
                continue
            }
            if stringValueOptions.contains(option) {
                guard index + 1 < arguments.count else { return "launch" }
                index += 2
                continue
            }
            if optionalValueOptions.contains(option) {
                if index + 1 < arguments.count, !arguments[index + 1].hasPrefix("-") {
                    index += 2
                } else {
                    index += 1
                }
                continue
            }

            // OMP treats an unknown bare long option as an extension flag that
            // consumes one value-like successor. Unknown short flags do not.
            if token.hasPrefix("--"),
               index + 1 < arguments.count,
               !arguments[index + 1].hasPrefix("-") {
                index += 2
            } else {
                index += 1
            }
        }
        return "launch"
    }

    /// Cursor accepts global flags before a root command. Only the default or
    /// explicit `agent` command is a one-shot run; ACP and worker commands are
    /// long-lived transports even if `--print` appears before the command.
    private static func cursorCommand(in arguments: [String]) -> String {
        let commands: Set<String> = [
            "agent", "login", "logout", "status", "whoami", "about", "models",
            "mcp", "plugin", "bedrock", "sandbox", "worker", "acp", "update", "ls", "resume",
            "create-chat", "generate-rule", "rule", "install-shell-integration",
            "uninstall-shell-integration", "setup", "help", "persist", "record",
            "shell-integration", "dev-login", "automations", "cloud", "env", "repo",
            "local-worker", "worker-server", "install", "cleanup-install-versions",
            "upgrade", "set-channel", "get-channel", "repaint-debug", "dev"
        ]
        let valueOptions: Set<String> = [
            "--api-key", "--auth-token", "-H", "--header", "-e", "--endpoint",
            "--add-dir", "--output-format", "--model", "--mode", "--sandbox",
            "--workspace", "--plugin-dir", "--worktree-base", "--statsig-overrides",
            "--website-url", "--agent-endpoint", "--base-url", "--local-agent-api-key",
            "--http-version", "--repo-endpoint", "--repo-http-version",
            "--background-shell-timeout", "--image", "--new-session-id",
            "--dev-raw-model-slug", "--system-prompt", "--conversation-history-file",
            "--harness", "--computer-use-coords", "--allowed-tools", "--exclude-tools",
            "--data-dir", "--min-version", "--conversation-group-id"
        ]
        let optionalValueOptions: Set<String> = ["--resume", "-w", "--worktree"]

        var index = 0
        while index < arguments.count {
            let token = arguments[index]
            if token == "--" { return "agent" }
            if !token.hasPrefix("-") {
                return commands.contains(token) ? token : "agent"
            }

            let option = token.split(separator: "=", maxSplits: 1).first.map(String.init) ?? token
            if token.contains("=") {
                index += 1
            } else if valueOptions.contains(option) {
                guard index + 1 < arguments.count else { return "agent" }
                index += 2
            } else if optionalValueOptions.contains(option),
                      index + 1 < arguments.count,
                      !arguments[index + 1].hasPrefix("-") {
                index += 2
            } else {
                index += 1
            }
        }
        return "agent"
    }

    /// Antigravity's print flags consume a prompt when written separately, and
    /// root commands may follow those values. Resolve the command so a literal
    /// prompt named `mic-serve` remains one-shot while the actual service does
    /// not become Running.
    private static func antigravityCommand(in arguments: [String]) -> String {
        let commands: Set<String> = [
            "agent", "agents", "changelog", "help", "install", "mcp", "mic-serve",
            "models", "plugin", "plugins", "remote-control", "update"
        ]
        let valueOptions: Set<String> = [
            "--add-dir", "--agent", "--conversation", "--effort", "--input-format",
            "--json-schema", "--log-file", "--mode", "--model", "--output-format",
            "-p", "--print", "--prompt", "--print-timeout", "--project",
            "-i", "--prompt-interactive"
        ]

        var index = 0
        while index < arguments.count {
            let token = arguments[index]
            if token == "--" { return "run" }
            if !token.hasPrefix("-") {
                return commands.contains(token) ? token : "run"
            }

            let option = token.split(separator: "=", maxSplits: 1).first.map(String.init) ?? token
            if token.contains("=") {
                index += 1
            } else if valueOptions.contains(option) {
                guard index + 1 < arguments.count else { return "run" }
                index += 2
            } else {
                index += 1
            }
        }
        return "run"
    }

    /// Grok accepts root commands after global headless options and their
    /// values. Those commands include persistent dashboards, agent servers,
    /// leaders, and arbitrary wrapped processes, so only a command-free root
    /// invocation is process-bound agent work.
    private static func grokCommand(in arguments: [String]) -> String? {
        let rootValueOptions: Set<String> = [
            "--agent", "--agents", "--allow", "--cwd", "--debug-file", "--deny",
            "--disallowed-tools", "--json-schema", "--leader-socket", "-m", "--model",
            "--max-turns", "--output-format", "-p", "--single", "--prompt-file",
            "--prompt-json", "--permission-mode", "-r", "--resume",
            "--reasoning-effort", "--effort", "--rules", "-s", "--session-id",
            "--sandbox", "--system-prompt-override", "--system-prompt", "--tools",
            "-w", "--worktree", "--worktree-ref", "--ref"
        ]
        let commands: Set<String> = [
            "agent", "clone", "completions", "dashboard", "doctor", "du", "disk-usage",
            "export", "help", "inspect", "leader", "login", "logout", "mcp", "memory",
            "models", "plugin", "sessions", "setup", "trace", "update", "version", "v",
            "worktree", "wrap"
        ]
        return firstRecognizedCommand(
            in: arguments,
            valueOptions: rootValueOptions,
            commands: commands
        )
    }

    private static func firstRecognizedCommand(
        in arguments: [String],
        valueOptions: Set<String>,
        commands: Set<String>
    ) -> String? {
        guard let index = firstRecognizedCommandIndex(
            in: arguments,
            valueOptions: valueOptions,
            commands: commands
        ) else {
            return nil
        }
        return arguments[index]
    }

    private static func firstRecognizedCommandIndex(
        in arguments: [String],
        valueOptions: Set<String>,
        commands: Set<String>
    ) -> Int? {
        var index = 0
        while index < arguments.count {
            let token = arguments[index]
            let assignmentOption = token.split(separator: "=", maxSplits: 1).first.map(String.init) ?? token
            if valueOptions.contains(assignmentOption) {
                if token.contains("=") {
                    index += 1
                } else {
                    index += min(2, arguments.count - index)
                }
                continue
            }
            if commands.contains(token) {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func isShortOptionWithAttachedValue(_ token: String, option: String) -> Bool {
        option.hasPrefix("-")
            && !option.hasPrefix("--")
            && token != option
            && token.hasPrefix(option)
    }

    private static func hasFlag(_ flags: String..., in arguments: [String]) -> Bool {
        arguments.contains { argument in
            flags.contains(argument)
                || flags.contains { argument.hasPrefix("\($0)=") }
        }
    }

    private static func hasOption(_ option: String, value: String, in arguments: [String]) -> Bool {
        for (index, argument) in arguments.enumerated() {
            if argument == "\(option)=\(value)" {
                return true
            }
            if argument == option,
               index + 1 < arguments.count,
               arguments[index + 1] == value {
                return true
            }
        }
        return false
    }

    /// Interpret only the wrapper's actual script/package slot. Scanning every
    /// later argv item would let an unrelated long-lived Node or Python process
    /// impersonate an agent merely by receiving `claude -p` as data.
    private static func wrappedAgentInvocation(
        wrapper: String,
        arguments: [String]
    ) -> (WatchedAgent, [String])? {
        var values = arguments
        if let first = values.first,
           URL(fileURLWithPath: first).lastPathComponent == wrapper {
            values.removeFirst()
        }
        guard !values.isEmpty else { return nil }

        let launcherIndex: Int
        switch wrapper {
        case "node", "nodejs", "python", "python3":
            // Interpreter options can select eval/module modes, in which every
            // following token is user argv rather than a script launcher.
            guard !values[0].hasPrefix("-") else { return nil }
            launcherIndex = 0
        case "npx":
            let valuelessOptions: Set<String> = [
                "-y", "--yes", "--quiet", "--no-install", "--ignore-existing"
            ]
            var index = 0
            while index < values.count, values[index].hasPrefix("-") {
                guard valuelessOptions.contains(values[index]) else { return nil }
                index += 1
            }
            guard index < values.count else { return nil }
            launcherIndex = index
        case "pnpm", "yarn":
            guard !values[0].hasPrefix("-") else { return nil }
            var index = 0
            if index < values.count, ["dlx", "exec", "x"].contains(values[index]) {
                index += 1
            }
            guard index < values.count, !values[index].hasPrefix("-") else { return nil }
            launcherIndex = index
        case "bun", "deno":
            var index = 0
            if ["x", "run"].contains(values[0]) {
                index = 1
            }
            guard index < values.count, !values[index].hasPrefix("-") else { return nil }
            launcherIndex = index
        default:
            return nil
        }

        let launcher = values[launcherIndex]
        guard let agent = agent(forVerifiedPackageLauncher: launcher) else {
            return nil
        }
        return (agent, Array(values.dropFirst(launcherIndex + 1)))
    }

    private static func argumentsAfterLeadingLauncher(
        _ arguments: [String],
        agent: WatchedAgent
    ) -> [String] {
        guard let first = arguments.first, argument(first, identifies: agent) else {
            return arguments
        }
        return Array(arguments.dropFirst())
    }

    private static func cursorAgentArguments(_ arguments: [String]) -> [String]? {
        let invocation = arguments.first.map {
            URL(fileURLWithPath: $0).lastPathComponent.lowercased() == "cursor"
                ? Array(arguments.dropFirst())
                : arguments
        } ?? []
        guard let command = invocation.first?.lowercased(),
              command == "agent" || command == "cursor-agent" || command.hasPrefix("agent-") else {
            return nil
        }
        return Array(invocation.dropFirst())
    }

    private static func argument(_ argument: String, identifies agent: WatchedAgent) -> Bool {
        let last = URL(fileURLWithPath: argument).lastPathComponent
        if agent.executableNames.contains(last) {
            return true
        }
        return agent.packageHints.contains { argumentContainsPackageHint(argument, hint: $0) }
    }

    private static func agent(forExecutable name: String) -> WatchedAgent? {
        guard allExecutables.contains(name) else { return nil }
        return WatchedAgent.allCases.first { $0.executableNames.contains(name) }
    }

    private static func agent(forPackageHint argument: String) -> WatchedAgent? {
        for agent in WatchedAgent.allCases {
            for hint in agent.packageHints {
                if argumentContainsPackageHint(argument, hint: hint) {
                    return agent
                }
            }
        }
        return nil
    }

    private static func agent(forVerifiedPackageLauncher launcher: String) -> WatchedAgent? {
        if let agent = agent(forPackageHint: launcher) {
            return agent
        }

        guard launcher.contains("/") || launcher.contains("\\") else {
            return nil
        }
        let shimName = URL(fileURLWithPath: launcher).lastPathComponent
        guard let expectedAgent = agent(forExecutable: shimName),
              !expectedAgent.packageHints.isEmpty else {
            return nil
        }
        let launcherURL = URL(fileURLWithPath: launcher)
        let originalPath = launcherURL.standardizedFileURL.path
        let resolvedPath = launcherURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolvedPath != originalPath,
              agent(forPackageHint: resolvedPath) == expectedAgent else {
            return nil
        }
        return expectedAgent
    }

    private static func argumentContainsPackageHint(_ argument: String, hint: String) -> Bool {
        if argument == hint { return true }
        let components = argument.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map(String.init)
        let hintComponents = hint.split(separator: "/").map(String.init)
        guard !hintComponents.isEmpty, components.count >= hintComponents.count else {
            return false
        }
        for start in 0...(components.count - hintComponents.count) {
            if Array(components[start..<(start + hintComponents.count)]) == hintComponents {
                return true
            }
        }
        return false
    }
}
