import XCTest
import Foundation
import CodexWaveCore

final class ClaudeIntegrationTests: XCTestCase {
    func testInstallPreservesUnrelatedHooksAndRoundTripsRemoval() throws {
        let original = Data("""
        {"env":{"KEEP":"yes"},"hooks":{"Stop":[{"matcher":"","hooks":[{"type":"command","command":"echo user-hook"}]}],"CustomEvent":[{"hooks":[{"type":"command","command":"custom"}]}]}}
        """.utf8)
        let path = "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"
        let installed = try ClaudeLifecycleHook.edit(original, hookPath: path, install: true)
        XCTAssertTrue(ClaudeLifecycleHook.isInstalled(installed, hookPath: path))
        XCTAssertEqual(try ClaudeLifecycleHook.edit(installed, hookPath: path, install: true), installed)
        let removed = try ClaudeLifecycleHook.edit(installed, hookPath: path, install: false)
        XCTAssertFalse(ClaudeLifecycleHook.isInstalled(removed, hookPath: path))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: original) as? NSDictionary,
                       try JSONSerialization.jsonObject(with: removed) as? NSDictionary)
    }

    func testMalformedSettingsAreRejectedBeforeAnyWrite() {
        XCTAssertThrowsError(try ClaudeLifecycleHook.edit(Data("{broken".utf8), hookPath: "/a", install: true))
        XCTAssertThrowsError(try ClaudeLifecycleHook.edit(Data("{\"hooks\":[]}".utf8), hookPath: "/a", install: true))
        XCTAssertThrowsError(try ClaudeLifecycleHook.edit(Data("{\"hooks\":{\"Stop\":{}}}".utf8), hookPath: "/a", install: true))
    }

    func testQuotedExecutablePathIsShellEscaped() {
        XCTAssertEqual(ClaudeLifecycleHook.command(hookPath: "/a'b/$(evil)/`x`"), "'/a'\\''b/$(evil)/`x`' event --source claude")
        XCTAssertTrue(OwnershipMatcher.owns(command: "'/a'\\''b/$(evil)/`x`' event --source claude", hookPath: "/a'b/$(evil)/`x`"))
        XCTAssertTrue(OwnershipMatcher.owns(command: "'/Volumes/Old/CodexWave.app/Contents/MacOS/codexwave-hook' --claude", hookPath: "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"), "an older install location is still ours")
        XCTAssertFalse(OwnershipMatcher.owns(command: "'/other/codexwave-hook' event --source claude", hookPath: "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"))
        XCTAssertFalse(OwnershipMatcher.owns(command: "terminal-notifier -message codexwave-hook", hookPath: "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"))
    }

    func testOnlyActualPermissionNotificationsCreateApproval() throws {
        for name in ["permission_prompt", "elicitation_dialog"] {
            let payload = try XCTUnwrap(ClaudeLifecycleHook.translatedPayload([
                "hook_event_name": "Notification", "notification_type": name,
                "cwd": "/private/demo", "message": "secret"
            ], processID: 123))
            let event = try XCTUnwrap(CodexNotifyEvent.parse(json: payload))
            XCTAssertEqual(event.kind, .approval)
            XCTAssertEqual(event.project, "demo")
            XCTAssertFalse(payload.contains("secret"))
        }
        XCTAssertNil(ClaudeLifecycleHook.translatedPayload([
            "hook_event_name": "Notification", "notification_type": "auth_success"
        ], processID: 123))
        let permission = try XCTUnwrap(ClaudeLifecycleHook.translatedPayload([
            "hook_event_name": "PermissionRequest", "tool_use_id": "toolu_1", "session_id": "s", "tool_input": "secret"
        ], processID: 123))
        XCTAssertEqual(CodexNotifyEvent.parse(json: permission)?.kind, .approval)
        XCTAssertFalse(permission.contains("secret"))
        XCTAssertNil(ClaudeLifecycleHook.translatedPayload([
            "hookEventName": "stop", "hook_event_name": "Stop", "sessionId": "grok-session"
        ], processID: 123), "Grok executes Claude's hooks with its own payload shape; it must not count as Claude")
    }

    func testChildToolEventCannotChangeParentAndToolFailureIsNotTurnFailure() throws {
        let child = try XCTUnwrap(ClaudeLifecycleHook.translatedPayload([
            "hook_event_name": "PostToolUse", "agent_id": "child", "session_id": "parent"
        ], processID: 123))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(child.utf8)) as? [String: Any])
        XCTAssertEqual(object["session"] as? String, "child")
        XCTAssertEqual(object["parent"] as? String, "parent")
        let continuing = try XCTUnwrap(ClaudeLifecycleHook.translatedPayload(["hook_event_name": "Stop", "stop_hook_active": true], processID: 123))
        XCTAssertEqual(CodexNotifyEvent.parse(json: continuing)?.state, .finishing)
        for (name, expected) in [("Stop", SignalKind.success), ("StopFailure", .failure), ("PostToolUseFailure", .running)] {
            let json = try XCTUnwrap(ClaudeLifecycleHook.translatedPayload(["hook_event_name": name], processID: 123))
            XCTAssertEqual(CodexNotifyEvent.parse(json: json)?.kind, expected)
        }
    }

    func testShutdownAfterSettleDoesNotEmitASecondCompletion() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pid = ProcessInfo.processInfo.processIdentifier
        for type in ["codexwave-agent-start", "codexwave-agent-settled"] {
            let json = "{\"type\":\"\(type)\",\"agent\":\"claude\",\"pid\":\(pid)}"
            XCTAssertTrue(try SignalEmitter.emit(json: json, directory: directory))
        }
        let shutdown = "{\"type\":\"codexwave-session-shutdown\",\"agent\":\"claude\",\"pid\":\(pid)}"
        XCTAssertFalse(try SignalEmitter.emit(json: shutdown, directory: directory))
        let events = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("notify-") }
        XCTAssertEqual(events.count, 2)
    }

    func testEmitterKeepsMetadataOnlyWithPrivatePermissions() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let pid = ProcessInfo.processInfo.processIdentifier
        let json = """
        {"type":"codexwave-agent-start","agent":"claude","pid":\(pid),"cwd":"/Users/private/plan\\nname","prompt":"secret","process_start_usec":1,"owner_bundle_id":"made.up"}
        """
        XCTAssertTrue(try SignalEmitter.emit(json: json, directory: directory))
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        for url in urls where url.pathExtension == "json" {
            let text = try String(contentsOf: url)
            XCTAssertFalse(text.contains("secret"))
            XCTAssertFalse(text.contains("/Users/private"))
            XCTAssertFalse(text.contains("made.up"))
            let event = try XCTUnwrap(CodexNotifyEvent.parse(json: text))
            XCTAssertEqual(event.project, "planname")
            XCTAssertNotEqual(event.processStartIdentifier, 1)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        }
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int, 0o700)
    }
}
