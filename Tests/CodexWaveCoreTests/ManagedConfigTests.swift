import XCTest
@testable import CodexWaveCore

/// Editing other tools' configuration files: refuse concurrent edits, keep
/// foreign entries and their positions, and leave the file exactly as it was
/// after install + remove.
final class ManagedConfigTests: XCTestCase {
    private let hook = "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("codexwave-managed-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func dictionary(_ data: Data) throws -> NSDictionary {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    private func groups(_ data: Data, _ event: String) throws -> [[String: Any]] {
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return (root["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
    }

    func testCommitRefusesWhenTheFileChangedUnderneath() throws {
        let url = directory.appendingPathComponent("hooks.json")
        let file = ManagedConfigFile(url: url)
        try Data("{\"a\":1}".utf8).write(to: url)
        let before = try file.read()
        let newer = Data("{\"a\":2,\"edited\":\"elsewhere\"}".utf8)
        try newer.write(to: url)
        XCTAssertThrowsError(try file.commit(before: before, after: Data("{\"a\":3}".utf8))) { error in
            XCTAssertEqual(error as? ManagedConfigError, .concurrentEdit)
        }
        XCTAssertEqual(try Data(contentsOf: url), newer, "the newer content survives")
        XCTAssertThrowsError(try file.remove(expecting: try XCTUnwrap(before))) { error in
            XCTAssertEqual(error as? ManagedConfigError, .concurrentEdit)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        try file.commit(before: newer, after: Data("{\"a\":3}".utf8))
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
    }

    func testOwnershipFollowsTheHelperSuffixAfterTheAppMoved() throws {
        let old = "/Volumes/Old/CodexWave.app/Contents/MacOS/codexwave-hook"
        let stale = try CodexIntegration.editor.edit(nil, hookPath: old, install: true)
        XCTAssertEqual(CodexIntegration.editor.status(stale, hookPath: hook), .needsUpdate, "an older install location is ours but outdated")
        let updated = try CodexIntegration.editor.edit(stale, hookPath: hook, install: true)
        XCTAssertEqual(CodexIntegration.editor.status(updated, hookPath: hook), .installed)
        XCTAssertFalse(String(decoding: updated, as: UTF8.self).contains("/Volumes/Old"), "the stale command is replaced, not duplicated")
        XCTAssertEqual(try groups(updated, "Stop").count, 1)
        XCTAssertFalse(OwnershipMatcher.owns(command: "'/other/codexwave-hook' event --source codex", hookPath: hook))
    }

    func testHookPathPolicyOnlyTrustsTheInstalledApp() {
        XCTAssertEqual(HookPathPolicy.verdict(hookPath: hook), .installedApp)
        XCTAssertEqual(HookPathPolicy.verdict(hookPath: "/Users/me/codexwave/.build/debug/codexwave-hook"), .developmentBuild)
        XCTAssertEqual(HookPathPolicy.verdict(hookPath: "/Volumes/Old/CodexWave.app/Contents/MacOS/codexwave-hook"), .developmentBuild)
        XCTAssertNoThrow(try HookPathPolicy.validateForInstall(hookPath: hook))
        XCTAssertThrowsError(try HookPathPolicy.validateForInstall(hookPath: "/tmp/codexwave-hook")) { error in
            guard case .developmentBuild? = error as? ManagedConfigError else { return XCTFail("\(error)") }
        }
    }

    func testCodexGroupsKeepTheirTrustIndicesAcrossInstallAndRemove() throws {
        let original = Data("""
        {"hooks":{"PostToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"superisland-hook"}]},
                                 {"matcher":"*","hooks":[{"type":"command","command":"superset-notify"}]}],
                  "PermissionRequest":[{"hooks":[{"type":"command","command":"crest-approvals","timeout":86400}]}],
                  "SessionStart":[{"hooks":[{"type":"command","command":"orca-status"}]}]}}
        """.utf8)
        let installed = try CodexIntegration.editor.edit(original, hookPath: hook, install: true)
        let post = try groups(installed, "PostToolUse")
        XCTAssertEqual(post.count, 3)
        XCTAssertEqual(post[0]["matcher"] as? String, "Bash", "index 0 is unchanged so hooks.state.…:post_tool_use:0:0 still applies")
        XCTAssertEqual(post[1]["matcher"] as? String, "*")
        XCTAssertEqual((post[2]["hooks"] as? [[String: Any]])?.first?["command"] as? String, CodexIntegration.editor.command(hookPath: hook))
        let permission = try groups(installed, "PermissionRequest")
        XCTAssertEqual((permission[0]["hooks"] as? [[String: Any]])?.first?["command"] as? String, "crest-approvals")
        XCTAssertEqual(permission.count, 2)
        XCTAssertEqual(try groups(installed, "SessionStart").count, 1, "events CodexWave does not register are untouched")
        XCTAssertEqual(CodexIntegration.editor.status(installed, hookPath: hook), .installed)

        let reinstalled = try CodexIntegration.editor.edit(installed, hookPath: hook, install: true)
        XCTAssertEqual(try dictionary(reinstalled), try dictionary(installed), "re-install is idempotent")

        let removed = try CodexIntegration.editor.edit(installed, hookPath: hook, install: false)
        XCTAssertEqual(try groups(removed, "PostToolUse").map { $0["matcher"] as? String }, ["Bash", "*"])
        XCTAssertEqual(try dictionary(removed), try dictionary(original))
    }

    func testCursorKeepsForeignEntriesAndVersion() throws {
        let original = Data("""
        {"version":1,"hooks":{"stop":[{"command":"/Users/me/.superset/hooks/cursor-hook.sh Stop"}],
                              "beforeShellExecution":[{"command":"/Users/me/.superset/hooks/cursor-hook.sh PermissionRequest"}],
                              "postToolUse":[{"command":"/Users/me/.superset/hooks/cursor-hook.sh Start","matcher":"^(Shell|MCP:.+)$"}]}}
        """.utf8)
        let installed = try CursorIntegration.editor.edit(original, hookPath: hook, install: true)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: installed) as? [String: Any])
        XCTAssertEqual(root["version"] as? Int, 1)
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        XCTAssertEqual((hooks["stop"] as? [[String: Any]])?.map { $0["command"] as? String },
                       ["/Users/me/.superset/hooks/cursor-hook.sh Stop", CursorIntegration.editor.command(hookPath: hook)])
        XCTAssertEqual((hooks["beforeShellExecution"] as? [[String: Any]])?.count, 1, "the permission poll is left to its owner and never registered by us")
        XCTAssertEqual((hooks["postToolUse"] as? [[String: Any]])?.first?["matcher"] as? String, "^(Shell|MCP:.+)$")
        XCTAssertEqual(CursorIntegration.editor.status(installed, hookPath: hook), .installed)
        let removed = try CursorIntegration.editor.edit(installed, hookPath: hook, install: false)
        XCTAssertEqual(try dictionary(removed), try dictionary(original))

        let fresh = try CursorIntegration.editor.edit(nil, hookPath: hook, install: true)
        XCTAssertEqual(try dictionary(fresh)["version"] as? Int, 1, "a new file gets the version Cursor expects")
    }

    func testUpdatingDesktopHooksRemovesOwnedPermissionHook() throws {
        let editor = CursorIntegration.editor
        let installed = try editor.edit(nil, hookPath: hook, install: true)
        var root = try XCTUnwrap(try JSONSerialization.jsonObject(with: installed) as? [String: Any])
        var hooks = try XCTUnwrap(root["hooks"] as? [String: [[String: String]]])
        XCTAssertNil(hooks["subagentStart"])
        let otherHook = ["command": "/path/to/other-subagent-hook"]
        hooks["subagentStart"] = [otherHook, ["command": editor.command(hookPath: hook)]]
        root["hooks"] = hooks
        let stale = try JSONSerialization.data(withJSONObject: root)

        XCTAssertEqual(editor.status(stale, hookPath: hook), .needsUpdate)
        let updated = try editor.edit(stale, hookPath: hook, install: true)
        XCTAssertEqual(editor.status(updated, hookPath: hook), .installed)
        let updatedHooks = try XCTUnwrap(try dictionary(updated)["hooks"] as? [String: [[String: String]]])
        XCTAssertEqual(updatedHooks["subagentStart"], [otherHook])
    }

    func testAntigravityKeepsOtherHookNames() throws {
        let original = Data("""
        {"orca-status":{"enabled":true,"PreToolUse":[{"command":"/Users/me/.orca/agent-hooks/agy-hook.sh","timeout":10}]},
         "disabled-thing":{"enabled":false}}
        """.utf8)
        let installed = try AntigravityIntegration.editor.edit(original, hookPath: hook, install: true)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: installed) as? [String: Any])
        XCTAssertEqual(Set(root.keys), ["orca-status", "disabled-thing", AntigravityHooksEditor.hookName])
        XCTAssertEqual(try dictionary(installed)["orca-status"] as? NSDictionary, try dictionary(original)["orca-status"] as? NSDictionary)
        let ours = try XCTUnwrap(root[AntigravityHooksEditor.hookName] as? [String: Any])
        XCTAssertEqual(ours["enabled"] as? Bool, true)
        for event in AntigravityHookTranslator.events {
            let command = (ours[event] as? [[String: Any]])?.first?["command"] as? String
            XCTAssertEqual(command, AntigravityIntegration.editor.command(hookPath: hook, event: event))
            XCTAssertTrue(command?.hasSuffix("--event \(event)") ?? false, "the payload has no event name, so the command carries it")
        }
        XCTAssertEqual(AntigravityIntegration.editor.status(installed, hookPath: hook), .installed)
        let removed = try AntigravityIntegration.editor.edit(installed, hookPath: hook, install: false)
        XCTAssertEqual(try dictionary(removed), try dictionary(original))
    }

    func testGrokFileIsCreatedWhollyOursAndDeletedOnRemove() throws {
        let url = directory.appendingPathComponent("hooks/codexwave.json")
        let grok = GrokIntegration(hooksURL: url)
        XCTAssertEqual(grok.status(hookPath: hook), .notInstalled)
        XCTAssertTrue(try grok.install(hookPath: hook))
        XCTAssertEqual(grok.status(hookPath: hook), .installed)
        XCTAssertFalse(try grok.install(hookPath: hook), "already current")
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let hooks = try XCTUnwrap(root["hooks"] as? [String: Any])
        XCTAssertEqual(Set(hooks.keys), Set(GrokHookTranslator.events))
        XCTAssertEqual((hooks["Notification"] as? [[String: Any]])?.first?["matcher"] as? String, GrokHookTranslator.notificationMatcher)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600)
        XCTAssertTrue(try grok.remove(hookPath: hook))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertFalse(try grok.remove(hookPath: hook))

        try Data("""
        {"hooks":{"Stop":[{"hooks":[{"type":"command","command":"someone-elses-hook"}]}]}}
        """.utf8).write(to: url)
        let foreign = try Data(contentsOf: url)
        guard case .conflict = grok.status(hookPath: hook) else { return XCTFail("a file we do not wholly own is a conflict") }
        XCTAssertThrowsError(try grok.install(hookPath: hook)) { XCTAssertEqual($0 as? ManagedConfigError, .conflict("codexwave.json")) }
        XCTAssertThrowsError(try grok.remove(hookPath: hook)) { XCTAssertEqual($0 as? ManagedConfigError, .conflict("codexwave.json")) }
        XCTAssertEqual(try Data(contentsOf: url), foreign)
    }

    func testEveryEditorRoundTripsThroughInstallAndRemove() throws {
        let claudeShape = Data("""
        {"env":{"KEEP":"yes"},"hooks":{"Stop":[{"matcher":"","hooks":[{"type":"command","command":"echo user-hook"}]}]}}
        """.utf8)
        for editor in [ClaudeLifecycleHook.editor, CodexIntegration.editor, GrokIntegration.editor] {
            let installed = try editor.edit(claudeShape, hookPath: hook, install: true)
            XCTAssertEqual(editor.status(installed, hookPath: hook), .installed, editor.source.rawValue)
            XCTAssertEqual(try dictionary(try editor.edit(installed, hookPath: hook, install: false)), try dictionary(claudeShape), editor.source.rawValue)
            let fromEmpty = try editor.edit(nil, hookPath: hook, install: true)
            XCTAssertEqual(try dictionary(try editor.edit(fromEmpty, hookPath: hook, install: false)), [:], editor.source.rawValue)
        }
        let cursorShape = Data("{\"version\":1,\"hooks\":{\"sessionStart\":[{\"command\":\"other\"}]}}".utf8)
        let cursorInstalled = try CursorIntegration.editor.edit(cursorShape, hookPath: hook, install: true)
        XCTAssertEqual(try dictionary(try CursorIntegration.editor.edit(cursorInstalled, hookPath: hook, install: false)), try dictionary(cursorShape))
        let antigravityShape = Data("{\"orca-status\":{\"enabled\":true}}".utf8)
        let antigravityInstalled = try AntigravityIntegration.editor.edit(antigravityShape, hookPath: hook, install: true)
        XCTAssertEqual(try dictionary(try AntigravityIntegration.editor.edit(antigravityInstalled, hookPath: hook, install: false)), try dictionary(antigravityShape))
    }
}
