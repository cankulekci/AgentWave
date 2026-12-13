import Foundation
import XCTest
import CodexWaveCore

final class CodexProcessMatcherTests: XCTestCase {
    func testCodexOnlyMatchesNonInteractiveRuns() {
        XCTAssertFalse(CodexProcessMatcher.matches(
            path: "/usr/local/bin/codex",
            arguments: ["/usr/local/bin/codex"]
        ))
        XCTAssertTrue(CodexProcessMatcher.matches(
            path: "/usr/local/bin/codex",
            arguments: ["/usr/local/bin/codex", "exec", "fix the tests"]
        ))
        XCTAssertTrue(CodexProcessMatcher.matches(
            path: "/usr/local/bin/codex",
            arguments: ["/usr/local/bin/codex", "review"]
        ))
    }

    func testAppBundleCodexMisses() {
        XCTAssertFalse(CodexProcessMatcher.matches(
            path: "/Applications/ChatGPT.app/Contents/MacOS/codex",
            arguments: []
        ))
    }

    func testNodeWrapperRequiresOneShotCodexCommand() {
        XCTAssertFalse(CodexProcessMatcher.matches(
            path: "/usr/local/bin/node",
            arguments: ["/usr/local/bin/node", "/usr/local/lib/node_modules/@openai/codex/bin/codex"]
        ))
        XCTAssertTrue(CodexProcessMatcher.matches(
            path: "/usr/local/bin/node",
            arguments: [
                "/usr/local/bin/node",
                "/usr/local/lib/node_modules/@openai/codex/bin/codex",
                "exec",
                "fix the tests"
            ]
        ))
    }

    func testNodeUnrelatedScriptMisses() {
        XCTAssertFalse(CodexProcessMatcher.matches(
            path: "/usr/local/bin/node",
            arguments: ["/Users/me/project/script.js"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/node",
            arguments: [
                "/usr/local/bin/node",
                "-e",
                "setInterval(() => {}, 60000)",
                "@anthropic-ai/claude-code",
                "-p"
            ]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/bin/python3",
            arguments: [
                "/usr/bin/python3",
                "-c",
                "import time; time.sleep(60)",
                "claude",
                "-p"
            ]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/npx",
            arguments: [
                "/usr/local/bin/npx",
                "unrelated-tool",
                "@openai/codex",
                "exec"
            ]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/npx",
            arguments: [
                "/usr/local/bin/npx",
                "unrelated-@openai/codex-copy",
                "exec"
            ]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/pnpm",
            arguments: [
                "/usr/local/bin/pnpm",
                "--filter",
                "@openai/codex",
                "exec",
                "sleep",
                "60"
            ]
        ))
    }

    func testWrappersRejectAgentNamedScriptsAndUnscopedPackages() {
        let invocations = [
            (
                "/usr/local/bin/node",
                ["/usr/local/bin/node", "/tmp/codex", "exec", "fix the tests"]
            ),
            (
                "/usr/bin/python3",
                ["/usr/bin/python3", "/tmp/claude", "--print", "fix the tests"]
            ),
            (
                "/usr/local/bin/npx",
                ["/usr/local/bin/npx", "claude", "--print", "fix the tests"]
            ),
            (
                "/usr/local/bin/pnpm",
                ["/usr/local/bin/pnpm", "exec", "codex", "exec", "fix the tests"]
            )
        ]

        for (path, arguments) in invocations {
            XCTAssertNil(
                AgentProcessMatcher.matchedAgent(path: path, arguments: arguments),
                "A raw script or unscoped package must not impersonate an agent"
            )
        }
    }

    func testWrapperAcceptsShimResolvingIntoOfficialPackage() throws {
        let temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexWaveMatcher-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: temporaryRoot) }

        let packageLauncher = temporaryRoot
            .appendingPathComponent("node_modules/@anthropic-ai/claude-code/cli.js")
        try FileManager.default.createDirectory(
            at: packageLauncher.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        XCTAssertTrue(FileManager.default.createFile(atPath: packageLauncher.path, contents: Data()))

        let shim = temporaryRoot.appendingPathComponent("bin/claude")
        try FileManager.default.createDirectory(
            at: shim.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.createSymbolicLink(at: shim, withDestinationURL: packageLauncher)

        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/node",
                arguments: ["/usr/local/bin/node", shim.path, "--print", "fix the tests"]
            ),
            .claude
        )
    }

    func testNpxOpenAICodexHits() {
        XCTAssertTrue(CodexProcessMatcher.matches(
            path: "/usr/local/bin/npx",
            arguments: ["/usr/local/bin/npx", "@openai/codex", "exec", "fix the tests"]
        ))
    }

    func testCodexWaveMisses() {
        XCTAssertFalse(CodexProcessMatcher.matches(path: "/Applications/CodexWave.app/Contents/MacOS/CodexWave", arguments: []))
        XCTAssertFalse(CodexProcessMatcher.matches(path: "/usr/local/bin/CodexWave", arguments: []))
    }

    func testIdlePiBinaryIsNotTreatedAsActiveWork() {
        XCTAssertNil(
            AgentProcessMatcher.matchedAgent(path: "/Users/example/.hermes/node/bin/pi", arguments: [])
        )
    }

    func testIdlePiNodeWrapperIsNotTreatedAsActiveWork() {
        XCTAssertNil(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/example/.hermes/node/bin/node",
                arguments: ["/Users/example/.hermes/node/bin/pi"]
            )
        )
    }

    func testBareInteractiveAgentsStayIdle() {
        let invocations: [(WatchedAgent, String)] = [
            (.codex, "/usr/local/bin/codex"),
            (.omp, "/usr/local/bin/omp"),
            (.claude, "/usr/local/bin/claude"),
            (.antigravity, "/Users/example/.local/bin/agy"),
            (.grok, "/Users/example/.grok/bin/grok"),
            (.cursor, "/Users/example/.local/bin/cursor-agent"),
            (.opencode, "/usr/local/bin/opencode"),
            (.opencode, "/usr/local/bin/opencode2")
        ]

        for (agent, path) in invocations {
            XCTAssertNil(
                AgentProcessMatcher.matchedAgent(path: path, arguments: [path]),
                "Bare \(agent.displayName) TUI must not count as active work"
            )
        }
    }

    func testLongLivedInteractiveAndServiceCommandsStayIdleForEveryAgent() {
        let invocations: [(WatchedAgent, String, [String])] = [
            (.codex, "/usr/local/bin/codex", ["/usr/local/bin/codex", "resume", "--last"]),
            (.codex, "/usr/local/bin/codex", ["/usr/local/bin/codex", "-c", "features.code_mode_host=true", "app-server"]),
            (.pi, "/usr/local/bin/pi", ["/usr/local/bin/pi", "--continue"]),
            (.omp, "/usr/local/bin/omp", ["/usr/local/bin/omp", "--continue"]),
            (.claude, "/usr/local/bin/claude", ["/usr/local/bin/claude", "--continue"]),
            (.antigravity, "/usr/local/bin/agy", ["/usr/local/bin/agy", "--prompt-interactive", "fix the tests"]),
            (.grok, "/usr/local/bin/grok", ["/usr/local/bin/grok", "--continue"]),
            (.cursor, "/usr/local/bin/cursor-agent", ["/usr/local/bin/cursor-agent", "--continue"]),
            (.opencode, "/usr/local/bin/opencode", ["/usr/local/bin/opencode", "serve"])
        ]

        for (agent, path, arguments) in invocations {
            XCTAssertNil(
                AgentProcessMatcher.matchedAgent(path: path, arguments: arguments),
                "Long-lived \(agent.displayName) command must not count as active work"
            )
        }
    }

    func testPersistentAutomationTransportsStayIdleBetweenTurns() {
        let invocations: [(WatchedAgent, String, [String])] = [
            (
                .omp,
                "/usr/local/bin/omp",
                ["/usr/local/bin/omp", "-p", "--mode", "rpc"]
            ),
            (
                .omp,
                "/usr/local/bin/omp",
                ["/usr/local/bin/omp", "--print", "--mode=rpc"]
            ),
            (
                .omp,
                "/usr/local/bin/omp",
                ["/usr/local/bin/omp", "--print", "--mode=rpc-ui"]
            ),
            (
                .omp,
                "/usr/local/bin/omp",
                ["/usr/local/bin/omp", "--print", "--mode=acp"]
            ),
            (
                .omp,
                "/usr/local/bin/omp",
                ["/usr/local/bin/omp", "acp", "--print"]
            ),
            (
                .omp,
                "/usr/local/bin/omp",
                ["/usr/local/bin/omp", "--approval-mode=yolo", "acp", "--print"]
            ),
            (
                .omp,
                "/usr/local/bin/omp",
                ["/usr/local/bin/omp", "--print", "browser-relay"]
            ),
            (
                .claude,
                "/usr/local/bin/claude",
                [
                    "/usr/local/bin/claude",
                    "-p",
                    "--input-format",
                    "stream-json",
                    "--output-format",
                    "stream-json"
                ]
            ),
            (
                .claude,
                "/usr/local/bin/claude",
                ["/usr/local/bin/claude", "--print", "--input-format=stream-json"]
            ),
            (
                .claude,
                "/usr/local/bin/claude",
                [
                    "/usr/local/bin/claude",
                    "daemon",
                    "run",
                    "-p",
                    "--json-path",
                    "/tmp/daemon.json"
                ]
            ),
            (
                .claude,
                "/usr/local/bin/claude",
                ["/usr/local/bin/claude", "attach", "session-id", "-p"]
            ),
            (
                .claude,
                "/usr/local/bin/claude",
                ["/usr/local/bin/claude", "--dangerously-skip-permissions", "daemon", "run", "-p"]
            ),
            (
                .antigravity,
                "/usr/local/bin/agy",
                ["/usr/local/bin/agy", "-p", "--input-format", "stream-json"]
            ),
            (
                .antigravity,
                "/usr/local/bin/agy",
                ["/usr/local/bin/agy", "--prompt", "--input-format=stream-json"]
            ),
            (
                .antigravity,
                "/usr/local/bin/agy",
                [
                    "/usr/local/bin/agy",
                    "--prompt",
                    "ignored",
                    "mic-serve",
                    "--addr",
                    "127.0.0.1:0"
                ]
            ),
            (
                .antigravity,
                "/usr/local/bin/agy",
                ["/usr/local/bin/agy", "--prompt=ignored", "remote-control", "start"]
            ),
            (
                .grok,
                "/usr/local/bin/grok",
                ["/usr/local/bin/grok", "agent", "serve"]
            ),
            (
                .grok,
                "/usr/local/bin/grok",
                [
                    "/usr/local/bin/grok",
                    "--prompt-file",
                    "/definitely/missing",
                    "agent",
                    "serve",
                    "--bind",
                    "127.0.0.1:0"
                ]
            ),
            (
                .grok,
                "/usr/local/bin/grok",
                ["/usr/local/bin/grok", "-p", "fix", "dashboard"]
            ),
            (
                .grok,
                "/usr/local/bin/grok",
                ["/usr/local/bin/grok", "-p", "fix", "wrap", "/bin/sleep", "30"]
            ),
            (
                .cursor,
                "/usr/local/bin/cursor-agent",
                ["/usr/local/bin/cursor-agent", "-p", "acp"]
            ),
            (
                .cursor,
                "/usr/local/bin/cursor-agent",
                [
                    "/usr/local/bin/cursor-agent",
                    "-p",
                    "--endpoint",
                    "https://api2.cursor.sh",
                    "acp"
                ]
            ),
            (
                .cursor,
                "/usr/local/bin/cursor-agent",
                [
                    "/usr/local/bin/cursor-agent",
                    "-p",
                    "--website-url",
                    "https://cursor.com",
                    "acp"
                ]
            ),
            (
                .cursor,
                "/usr/local/bin/cursor-agent",
                ["/usr/local/bin/cursor-agent", "--print", "worker", "start"]
            ),
            (
                .cursor,
                "/usr/local/bin/cursor-agent",
                ["/usr/local/bin/cursor-agent", "-p", "persist", "attach", "session-id"]
            ),
            (
                .cursor,
                "/usr/local/bin/cursor-agent",
                ["/usr/local/bin/cursor-agent", "-p", "bedrock", "configure"]
            ),
            (
                .cursor,
                "/usr/local/bin/cursor-agent",
                ["/usr/local/bin/cursor-agent", "-p", "record"]
            ),
            (
                .cursor,
                "/usr/local/bin/cursor-agent",
                ["/usr/local/bin/cursor-agent", "--print", "worker-server"]
            ),
            (
                .opencode,
                "/usr/local/bin/opencode",
                ["/usr/local/bin/opencode", "acp"]
            ),
            (
                .opencode,
                "/usr/local/bin/opencode",
                ["/usr/local/bin/opencode", "run", "--interactive", "fix the tests"]
            ),
            (
                .opencode,
                "/usr/local/bin/opencode",
                ["/usr/local/bin/opencode", "run", "-i", "fix the tests"]
            ),
            (
                .opencode,
                "/usr/local/bin/opencode2",
                ["/usr/local/bin/opencode2", "run", "--wizard", "fix the tests"]
            ),
            (
                .opencode,
                "/usr/local/bin/opencode2",
                ["/usr/local/bin/opencode2", "--wizard", "run", "fix the tests"]
            ),
            (
                .opencode,
                "/usr/local/bin/opencode2",
                ["/usr/local/bin/opencode2", "--standalone"]
            )
        ]

        for (agent, path, arguments) in invocations {
            XCTAssertNil(
                AgentProcessMatcher.matchedAgent(path: path, arguments: arguments),
                "Persistent \(agent.displayName) transport must not count as active work"
            )
        }
    }

    func testPromptTextCannotImpersonateAHeadlessFlagOrCodexCommand() {
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/claude",
            arguments: ["/usr/local/bin/claude", "--", "--print"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/agy",
            arguments: ["/usr/local/bin/agy", "--", "--prompt=fix the tests"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/codex",
            arguments: ["/usr/local/bin/codex", "--model", "review", "fix the tests"]
        ))
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/codex",
                arguments: ["/usr/local/bin/codex", "--model", "gpt-5", "exec", "fix the tests"]
            ),
            .codex
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/codex",
                arguments: ["/usr/local/bin/codex", "-C", "/repo", "exec", "fix the tests"]
            ),
            .codex
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/codex",
                arguments: [
                    "/usr/local/bin/codex",
                    "--image=/tmp/reference.png",
                    "exec",
                    "fix the tests"
                ]
            ),
            .codex
        )
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/codex",
            arguments: ["/usr/local/bin/codex", "--image"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/codex",
            arguments: ["/usr/local/bin/codex", "-p", "work-profile"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/opencode",
            arguments: ["/usr/local/bin/opencode", "-p", "interactive prompt"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/opencode",
            arguments: ["/usr/local/bin/opencode", "serve", "-p", "4096"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/opencode2",
            arguments: ["/usr/local/bin/opencode2", "--standalone"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/opencode2",
            arguments: ["/usr/local/bin/opencode2", "--server", "http://localhost:4096"]
        ))
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/omp",
                arguments: ["/usr/local/bin/omp", "-p", "--", "acp"]
            ),
            .omp
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/agy",
                arguments: ["/usr/local/bin/agy", "-p", "--", "mic-serve"]
            ),
            .antigravity
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/grok",
                arguments: ["/usr/local/bin/grok", "-p", "--", "agent", "serve"]
            ),
            .grok
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/opencode2",
                arguments: ["/usr/local/bin/opencode2", "run", "--", "--wizard"]
            ),
            .opencode
        )
    }

    func testExplicitOneShotRunsAreTracked() {
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/omp",
                arguments: ["/usr/local/bin/omp", "--print", "fix the tests"]
            ),
            .omp
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/claude",
                arguments: ["/usr/local/bin/claude", "-p", "fix the tests"]
            ),
            .claude
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/claude",
                arguments: ["/usr/local/bin/claude", "-p", "daemon"]
            ),
            .claude,
            "A print prompt named like a root command must remain one-shot"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/claude",
                arguments: ["/usr/local/bin/claude", "gateway", "-p"]
            ),
            .claude,
            "Claude reinterprets ordinary command-looking positionals under print mode"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/example/.grok/bin/grok",
                arguments: ["/Users/example/.grok/bin/grok", "--single=fix the tests"]
            ),
            .grok
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/example/.grok/bin/grok",
                arguments: ["/Users/example/.grok/bin/grok", "-p", "dashboard"]
            ),
            .grok,
            "A single-prompt value named like a root command must remain one-shot"
        )
        XCTAssertNil(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/example/.grok/bin/grok",
                arguments: ["/Users/example/.grok/bin/grok", "agent"]
            ),
            "An unverified long-lived Grok subcommand must not count as active work"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/example/.local/bin/agy",
                arguments: ["/Users/example/.local/bin/agy", "--prompt=fix the tests"]
            ),
            .antigravity
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/example/.local/bin/agy",
                arguments: ["/Users/example/.local/bin/agy", "-p", "mic-serve"]
            ),
            .antigravity,
            "A print-prompt value named like a service command must remain one-shot"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/claude",
                arguments: ["/usr/local/bin/claude", "ultrareview", "1234", "--json"]
            ),
            .claude
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/omp",
                arguments: ["/usr/local/bin/omp", "commit"]
            ),
            .omp
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/omp",
                arguments: ["/usr/local/bin/omp", "--cwd", "/repo", "commit"]
            ),
            .omp
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/omp",
                arguments: ["/usr/local/bin/omp", "--mode", "rpc", "commit"]
            ),
            .omp,
            "Launch-only flags are stripped before OMP dispatches commit"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/omp",
                arguments: ["/usr/local/bin/omp", "--model", "acp", "--print", "fix the tests"]
            ),
            .omp,
            "A flag value named like a service command must remain a one-shot launch"
        )
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/omp",
            arguments: ["/usr/local/bin/omp", "help", "--print"]
        ))
    }

    func testClaudeNpmPackageHits() {
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/npx",
                arguments: [
                    "/usr/local/bin/npx",
                    "@anthropic-ai/claude-code",
                    "--print",
                    "fix the tests"
                ]
            )?.displayName,
            "Claude"
        )
    }

    func testUnrelatedNodeMisses() {
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/node",
            arguments: ["/Users/me/project/server.js"]
        ))
    }

    func testCursorAgentHitsButEditorMisses() {
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/Users/me/.local/bin/cursor-agent",
            arguments: ["/Users/me/.local/bin/cursor-agent"]
        ))
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/me/.local/bin/cursor-agent",
                arguments: ["/Users/me/.local/bin/cursor-agent", "--print", "fix the tests"]
            )?.displayName,
            "Grok Build Desktop"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/me/.local/bin/cursor-agent",
                arguments: [
                    "/Users/me/.local/bin/cursor-agent",
                    "--model",
                    "acp",
                    "--print",
                    "fix the tests"
                ]
            ),
            .cursor,
            "A model value named like a service command must remain a one-shot agent run"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/cursor",
                arguments: ["/usr/local/bin/cursor", "agent", "--print", "fix the tests"]
            )?.displayName,
            "Grok Build Desktop"
        )
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/cursor",
            arguments: ["/usr/local/bin/cursor", "agent"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/cursor",
            arguments: ["/usr/local/bin/cursor", "agent", "-p", "acp"]
        ))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(path: "/usr/local/bin/cursor", arguments: ["."]))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/Applications/Cursor.app/Contents/MacOS/Cursor",
            arguments: []
        ))
    }

    func testEnabledFilterStillAppliesToOneShotAgy() {
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/Users/example/.local/bin/agy",
            arguments: ["/Users/example/.local/bin/agy", "-p", "fix the tests"],
            enabled: []
        ))
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/example/.local/bin/agy",
                arguments: ["/Users/example/.local/bin/agy", "-p", "fix the tests"],
                enabled: [.antigravity]
            )?.displayName,
                "Antigravity"
        )
        XCTAssertTrue(WatchedAgent.defaultEnabled.contains(.antigravity))
        XCTAssertTrue(WatchedAgent.defaultEnabled.contains(.codex))
    }

    func testOpenCodeHits() {
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/opencode",
            arguments: ["/usr/local/bin/opencode"]
        ))
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/opencode",
                arguments: ["/usr/local/bin/opencode", "run", "fix the tests"]
            )?.displayName,
            "OpenCode"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/npx",
                arguments: ["/usr/local/bin/npx", "opencode-ai", "run", "fix the tests"]
            )?.displayName,
            "OpenCode"
        )
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/usr/local/bin/opencode2",
            arguments: ["/usr/local/bin/opencode2"]
        ))
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/opencode2",
                arguments: ["/usr/local/bin/opencode2", "run", "fix the tests"]
            ),
            .opencode
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/opencode",
                arguments: ["/usr/local/bin/opencode", "--pure", "--log-level", "INFO", "run", "fix the tests"]
            ),
            .opencode
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/opencode2",
                arguments: ["/usr/local/bin/opencode2", "--standalone", "run", "fix the tests"]
            ),
            .opencode
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/opencode2",
                arguments: [
                    "/usr/local/bin/opencode2",
                    "--server=http://localhost:4096",
                    "run",
                    "fix the tests"
                ]
            ),
            .opencode
        )
    }
}
