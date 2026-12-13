import XCTest
@testable import CodexWaveCore

/// Each translator reads lifecycle fields only. Raw events are then pushed
/// through the emitter to prove nothing identifiable reaches disk.
final class HookTranslatorTests: XCTestCase {
    private var directory: URL!
    private var pid: Int32 { Int32(ProcessInfo.processInfo.processIdentifier) }
    private static let forbiddenKeys = ["prompt", "last_assistant_message", "tool_input", "transcript_path", "message"]
    private static let allowedKeys: Set<String> = ["schema", "integration", "engine", "state", "session", "turn", "parent",
                                                   "request_id", "pid", "cwd", "shutdown"]

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("codexwave-translators-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func context(_ source: IntegrationID, event: String? = nil) -> HookContext {
        HookContext(source: source, processID: pid, eventName: event)
    }

    private func translate(_ source: IntegrationID, _ json: String, event: String? = nil,
                           file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
        let raw = try XCTUnwrap(HookTranslators.translate(source: source, input: HookFixtures.object(json), context: context(source, event: event)),
                                "expected a raw event", file: file, line: line)
        XCTAssertEqual(raw["schema"] as? Int, 2, file: file, line: line)
        XCTAssertEqual(raw["integration"] as? String, source.rawValue, file: file, line: line)
        XCTAssertEqual(raw["pid"] as? Int, Int(pid), "pid comes from the context, never the payload", file: file, line: line)
        for key in Self.forbiddenKeys { XCTAssertNil(raw[key], "\(key) must not be translated", file: file, line: line) }
        XCTAssertTrue(Set(raw.keys).isSubset(of: Self.allowedKeys), "unexpected keys \(raw.keys.sorted())", file: file, line: line)
        return raw
    }

    private func assertNil(_ source: IntegrationID, _ json: String, event: String? = nil, _ message: String,
                           file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(HookTranslators.translate(source: source, input: HookFixtures.object(json), context: context(source, event: event)),
                     message, file: file, line: line)
    }

    /// Emits the raw object and returns the newest written event text plus the parsed event.
    private func emitted(_ raw: [String: Any], file: StaticString = #filePath, line: UInt = #line) throws -> (String, CodexNotifyEvent) {
        if raw["shutdown"] as? Bool == true {
            // A shutdown only counts for a session the mailbox has seen running.
            var running = raw
            running["state"] = SessionState.running.rawValue
            running.removeValue(forKey: "shutdown")
            XCTAssertTrue(try SignalEmitter.emit(raw: running, directory: directory), file: file, line: line)
        }
        XCTAssertTrue(try SignalEmitter.emit(raw: raw, directory: directory), file: file, line: line)
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("notify-") }
        var newest: (String, CodexNotifyEvent)?
        for url in urls {
            defer { try? FileManager.default.removeItem(at: url) }
            let text = try String(contentsOf: url)
            let event = try XCTUnwrap(CodexNotifyEvent.parse(json: text), file: file, line: line)
            if newest == nil || (event.sequence ?? 0, event.occurredAt ?? .distantPast) > (newest!.1.sequence ?? 0, newest!.1.occurredAt ?? .distantPast) {
                newest = (text, event)
            }
        }
        for marker in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            where marker.lastPathComponent.hasPrefix("active-") {
            try FileManager.default.removeItem(at: marker)
        }
        return try XCTUnwrap(newest, file: file, line: line)
    }

    /// The written file carries hashed identifiers and none of the raw values.
    private func assertPrivate(_ raw: [String: Any], rawValues: [String], file: StaticString = #filePath, line: UInt = #line) throws {
        let (text, event) = try emitted(raw, file: file, line: line)
        XCTAssertEqual(event.state.rawValue, raw["state"] as? String, file: file, line: line)
        XCTAssertEqual(event.project, "demo", file: file, line: line)
        XCTAssertTrue(IdentityHash.isHashed(try XCTUnwrap(event.session, file: file, line: line)), file: file, line: line)
        for key in ["turn", "parent", "request_id"] where raw[key] != nil {
            let written = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], file: file, line: line)[key] as? String
            XCTAssertTrue(IdentityHash.isHashed(try XCTUnwrap(written, "\(key) missing", file: file, line: line)), file: file, line: line)
        }
        for value in rawValues + [HookFixtures.cwd, "/Users/me", "secret", "\"cwd\""] {
            XCTAssertFalse(text.contains(value), "written event leaks \(value)", file: file, line: line)
        }
    }

    // MARK: Claude

    func testClaudeTranslatesLifecycleFieldsOnly() throws {
        let prompt = try translate(.claude, HookFixtures.claude.userPromptSubmit)
        XCTAssertEqual(prompt["state"] as? String, "running")
        XCTAssertEqual(prompt["session"] as? String, "claude-sess-1")
        XCTAssertEqual(prompt["turn"] as? String, "claude-prompt-1")
        XCTAssertEqual(prompt["cwd"] as? String, HookFixtures.cwd)
        try assertPrivate(prompt, rawValues: ["claude-sess-1", "claude-prompt-1"])

        let permission = try translate(.claude, HookFixtures.claude.permissionRequest)
        XCTAssertEqual(permission["state"] as? String, "waiting_approval")
        XCTAssertEqual(permission["request_id"] as? String, "toolu_01SECRET")
        try assertPrivate(permission, rawValues: ["toolu_01SECRET", "claude-sess-1"])

        for type in ["permission_prompt", "elicitation_dialog"] {
            XCTAssertEqual(try translate(.claude, HookFixtures.claude.notification(type))["state"] as? String, "waiting_approval", type)
        }
        for type in ["idle_prompt", "agent_needs_input"] {
            XCTAssertEqual(try translate(.claude, HookFixtures.claude.notification(type))["state"] as? String, "waiting_input", type)
        }
        assertNil(.claude, HookFixtures.claude.notification("auth_success"), "informational notifications are not states")

        let child = try translate(.claude, HookFixtures.claude.subagentStop)
        XCTAssertEqual(child["state"] as? String, "completed")
        XCTAssertEqual(child["session"] as? String, "claude-agent-7")
        XCTAssertEqual(child["parent"] as? String, "claude-sess-1")
        try assertPrivate(child, rawValues: ["claude-agent-7", "claude-sess-1"])

        XCTAssertEqual(try translate(.claude, HookFixtures.claude.stop(active: true))["state"] as? String, "finishing")
        XCTAssertEqual(try translate(.claude, HookFixtures.claude.stop(active: false))["state"] as? String, "completed")

        let end = try translate(.claude, HookFixtures.claude.sessionEnd)
        XCTAssertEqual(end["state"] as? String, "ended")
        XCTAssertEqual(end["shutdown"] as? Bool, true)
        try assertPrivate(end, rawValues: ["claude-sess-1", "prompt_input_exit"])
    }

    // MARK: Codex

    func testCodexTranslatesTurnsInterruptsAndApprovals() throws {
        let prompt = try translate(.codex, HookFixtures.codex.userPromptSubmit)
        XCTAssertEqual(prompt["state"] as? String, "running")
        XCTAssertEqual(prompt["session"] as? String, "codex-thread-1")
        XCTAssertEqual(prompt["turn"] as? String, "codex-turn-1")
        try assertPrivate(prompt, rawValues: ["codex-thread-1", "codex-turn-1", "gpt-5-codex"])

        let permission = try translate(.codex, HookFixtures.codex.permissionRequest)
        XCTAssertEqual(permission["state"] as? String, "waiting_approval")
        XCTAssertEqual(permission["request_id"] as? String, "codex-call-9")
        try assertPrivate(permission, rawValues: ["codex-call-9", "codex-thread-1"])

        let interrupt = try translate(.codex, HookFixtures.codex.interrupt)
        XCTAssertEqual(interrupt["state"] as? String, "cancelled", "an interrupt is a cancellation, never a failure")
        try assertPrivate(interrupt, rawValues: ["codex-thread-1", "codex-turn-1"])

        XCTAssertEqual(try translate(.codex, HookFixtures.codex.stop(active: true))["state"] as? String, "finishing")
        XCTAssertEqual(try translate(.codex, HookFixtures.codex.stop(active: false))["state"] as? String, "completed")

        let end = try translate(.codex, HookFixtures.codex.sessionEnd)
        XCTAssertEqual(end["state"] as? String, "ended")
        XCTAssertEqual(end["shutdown"] as? Bool, true)
        try assertPrivate(end, rawValues: ["codex-thread-1"])
    }

    // MARK: Cursor

    func testCursorUsesConversationAndGenerationAndIgnoresPermissionPolls() throws {
        let prompt = try translate(.cursor, HookFixtures.cursor.beforeSubmitPrompt)
        XCTAssertEqual(prompt["state"] as? String, "running")
        XCTAssertEqual(prompt["session"] as? String, "cursor-conv-1")
        XCTAssertEqual(prompt["turn"] as? String, "cursor-gen-1")
        XCTAssertEqual(prompt["cwd"] as? String, HookFixtures.cwd, "the first workspace root names the project")
        try assertPrivate(prompt, rawValues: ["cursor-conv-1", "cursor-gen-1"])

        for (status, expected) in [("completed", "completed"), ("aborted", "cancelled"), ("error", "failed")] {
            let stop = try translate(.cursor, HookFixtures.cursor.stop(status))
            XCTAssertEqual(stop["state"] as? String, expected, status)
            try assertPrivate(stop, rawValues: ["cursor-conv-1", "cursor-gen-1"])
        }
        assertNil(.cursor, HookFixtures.cursor.beforeShellExecution, "beforeShellExecution asks the hook for a decision; it is not a waiting state")

        let end = try translate(.cursor, HookFixtures.cursor.sessionEnd)
        XCTAssertEqual(end["state"] as? String, "ended")
        XCTAssertEqual(end["shutdown"] as? Bool, true)
    }

    // MARK: Grok

    func testGrokReadsCamelCaseIdentifiersAndIsRejectedByClaude() throws {
        let prompt = try translate(.grok, HookFixtures.grok.userPromptSubmit)
        XCTAssertEqual(prompt["state"] as? String, "running")
        XCTAssertEqual(prompt["session"] as? String, "grok-sess-1")
        XCTAssertEqual(prompt["turn"] as? String, "grok-prompt-1")
        try assertPrivate(prompt, rawValues: ["grok-sess-1", "grok-prompt-1"])

        let cancelled = try translate(.grok, HookFixtures.grok.stopCancelled)
        XCTAssertEqual(cancelled["state"] as? String, "cancelled")
        try assertPrivate(cancelled, rawValues: ["grok-sess-1", "user_interrupt"])

        let failed = try translate(.grok, HookFixtures.grok.stopFailure)
        XCTAssertEqual(failed["state"] as? String, "failed")
        try assertPrivate(failed, rawValues: ["grok-sess-1", "secret error"])

        let approval = try translate(.grok, HookFixtures.grok.notification("permission_prompt"))
        XCTAssertEqual(approval["state"] as? String, "waiting_approval")
        try assertPrivate(approval, rawValues: ["grok-sess-1", "grok-prompt-1"])
        assertNil(.grok, HookFixtures.grok.notification("idle_prompt"), "Grok's idle_prompt arrives long after the turn settled")

        assertNil(.claude, HookFixtures.grok.claudeSettingsShape, "a Grok payload reaching Claude's hooks must not become a Claude session")
        XCTAssertEqual(try translate(.grok, HookFixtures.grok.claudeSettingsShape)["state"] as? String, "completed")
    }

    // MARK: Antigravity

    func testAntigravityTakesTheEventNameFromTheContext() throws {
        assertNil(.antigravity, HookFixtures.antigravity.preInvocation, "without --event the payload cannot be classified")

        let running = try translate(.antigravity, HookFixtures.antigravity.preInvocation, event: "PreInvocation")
        XCTAssertEqual(running["state"] as? String, "running")
        XCTAssertEqual(running["session"] as? String, "ag-conv-1")
        XCTAssertEqual(running["cwd"] as? String, HookFixtures.cwd, "the first workspace path names the project")
        try assertPrivate(running, rawValues: ["ag-conv-1"])

        for (reason, idle, expected) in [("model_stop", true, "completed"), ("model_stop", false, "finishing"),
                                         ("error", true, "failed"), ("max_steps_exceeded", true, "failed")] {
            let stop = try translate(.antigravity, HookFixtures.antigravity.stop(reason: reason, fullyIdle: idle), event: "Stop")
            XCTAssertEqual(stop["state"] as? String, expected, "\(reason) fullyIdle=\(idle)")
            XCTAssertEqual(stop["turn"] as? String, "3", "the execution number scopes the turn")
            try assertPrivate(stop, rawValues: ["ag-conv-1", reason])
        }
        assertNil(.antigravity, HookFixtures.antigravity.postInvocation, event: "PostInvocation",
                  "PostInvocation ends one model call, not the task")
    }
}
