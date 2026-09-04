import XCTest
import CodexWaveCore

final class CodexProcessMatcherTests: XCTestCase {
    func testStandaloneCodexHits() {
        XCTAssertTrue(CodexProcessMatcher.matches(path: "/usr/local/bin/codex", arguments: []))
    }

    func testAppBundleCodexMisses() {
        XCTAssertFalse(CodexProcessMatcher.matches(
            path: "/Applications/ChatGPT.app/Contents/MacOS/codex",
            arguments: []
        ))
    }

    func testNodeWrapperWithCodexHits() {
        XCTAssertTrue(CodexProcessMatcher.matches(
            path: "/usr/local/bin/node",
            arguments: ["/usr/local/lib/node_modules/@openai/codex/bin/codex"]
        ))
    }

    func testNodeUnrelatedScriptMisses() {
        XCTAssertFalse(CodexProcessMatcher.matches(
            path: "/usr/local/bin/node",
            arguments: ["/Users/me/project/script.js"]
        ))
    }

    func testNpxOpenAICodexHits() {
        XCTAssertTrue(CodexProcessMatcher.matches(
            path: "/usr/local/bin/npx",
            arguments: ["@openai/codex"]
        ))
    }

    func testCodexWaveMisses() {
        XCTAssertFalse(CodexProcessMatcher.matches(path: "/Applications/CodexWave.app/Contents/MacOS/CodexWave", arguments: []))
        XCTAssertFalse(CodexProcessMatcher.matches(path: "/usr/local/bin/CodexWave", arguments: []))
    }

    func testPiBinaryHits() {
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(path: "/Users/canka/.hermes/node/bin/pi", arguments: [])?.displayName,
            "Pi"
        )
    }

    func testNodePiScriptHits() {
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/canka/.hermes/node/bin/node",
                arguments: ["/Users/canka/.hermes/node/bin/pi"]
            )?.displayName,
            "Pi"
        )
    }

    func testOmpClaudeGrokAgyHit() {
        XCTAssertEqual(AgentProcessMatcher.matchedAgent(path: "/usr/local/bin/omp", arguments: [])?.displayName, "OMP")
        XCTAssertEqual(AgentProcessMatcher.matchedAgent(path: "/usr/local/bin/claude", arguments: [])?.displayName, "Claude")
        XCTAssertEqual(AgentProcessMatcher.matchedAgent(path: "/Users/canka/.grok/bin/grok", arguments: [])?.displayName, "Grok")
        XCTAssertEqual(AgentProcessMatcher.matchedAgent(path: "/Users/canka/.local/bin/agy", arguments: [])?.displayName, "Antigravity")
        XCTAssertEqual(AgentProcessMatcher.matchedAgent(path: "/usr/local/bin/antigravity", arguments: [])?.displayName, "Antigravity")
    }

    func testClaudeNpmPackageHits() {
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/npx",
                arguments: ["@anthropic-ai/claude-code"]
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
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(path: "/Users/me/.local/bin/cursor-agent", arguments: [])?.displayName,
            "Cursor"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(path: "/usr/local/bin/cursor", arguments: ["agent"])?.displayName,
            "Cursor"
        )
        XCTAssertNil(AgentProcessMatcher.matchedAgent(path: "/usr/local/bin/cursor", arguments: ["."]))
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/Applications/Cursor.app/Contents/MacOS/Cursor",
            arguments: []
        ))
    }

    func testEnabledFilterIgnoresDisabledAgy() {
        XCTAssertNil(AgentProcessMatcher.matchedAgent(
            path: "/Users/canka/.local/bin/agy",
            arguments: [],
            enabled: WatchedAgent.defaultEnabled
        ))
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/Users/canka/.local/bin/agy",
                arguments: [],
                enabled: [.antigravity]
            )?.displayName,
                "Antigravity"
        )
        XCTAssertFalse(WatchedAgent.defaultEnabled.contains(.antigravity))
        XCTAssertTrue(WatchedAgent.defaultEnabled.contains(.codex))
    }

    func testOpenCodeHits() {
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(path: "/usr/local/bin/opencode", arguments: [])?.displayName,
            "OpenCode"
        )
        XCTAssertEqual(
            AgentProcessMatcher.matchedAgent(
                path: "/usr/local/bin/npx",
                arguments: ["opencode-ai"]
            )?.displayName,
            "OpenCode"
        )
    }
}
