import Foundation

public enum ClaudeLifecycleHook {
    public static var settingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }
    private static let events = ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
                                 "Notification", "ElicitationResult", "Stop", "StopFailure", "SessionEnd"]

    public static func translatedPayload(_ input: [String: Any], processID: Int32) -> String? {
        // Child-agent tool events must not overwrite the parent conversation's state.
        guard input["agent_id"] == nil,
              let name = input["hook_event_name"] as? String else { return nil }
        let type: String
        switch name {
        case "UserPromptSubmit": type = "codexwave-agent-start"
        case "PreToolUse", "PostToolUse", "PostToolUseFailure", "ElicitationResult": type = "codexwave-agent-resumed"
        case "Notification":
            guard let notification = input["notification_type"] as? String,
                  ["permission_prompt", "elicitation_dialog"].contains(notification) else { return nil }
            type = "codexwave-approval-requested"
        case "Stop": type = "codexwave-agent-settled"
        case "StopFailure": type = "codexwave-agent-failed"
        case "SessionEnd": type = "codexwave-session-shutdown"
        default: return nil
        }
        var payload: [String: Any] = ["type": type, "agent": "claude", "pid": processID]
        if let cwd = input["cwd"] as? String { payload["cwd"] = cwd }
        guard let data = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func command(hookPath: String) -> String {
        "'" + hookPath.replacingOccurrences(of: "'", with: "'\\''") + "' --claude"
    }

    public static func edit(_ data: Data?, hookPath: String, install: Bool) throws -> Data {
        var root: [String: Any] = [:]
        if let data {
            guard let parsed = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw CocoaError(.propertyListReadCorrupt)
            }
            root = parsed
        }
        if root["hooks"] != nil && !(root["hooks"] is [String: Any]) { throw CocoaError(.propertyListReadCorrupt) }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in events {
            if hooks[event] != nil && !(hooks[event] is [[String: Any]]) { throw CocoaError(.propertyListReadCorrupt) }
            var groups = hooks[event] as? [[String: Any]] ?? []
            groups = try groups.compactMap { group in
                guard let handlers = group["hooks"] as? [[String: Any]] else { throw CocoaError(.propertyListReadCorrupt) }
                let remaining = handlers.filter { !isManaged($0, hookPath: hookPath) }
                if remaining.isEmpty && !handlers.isEmpty { return nil }
                var copy = group
                copy["hooks"] = remaining
                return copy
            }
            if install {
                var group: [String: Any] = ["hooks": [["type": "command", "command": command(hookPath: hookPath), "timeout": 3]]]
                if event == "Notification" { group["matcher"] = "permission_prompt|elicitation_dialog" }
                groups.append(group)
            }
            if groups.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = groups }
        }
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    public static func isInstalled(_ data: Data?, hookPath: String) -> Bool {
        guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { event in
            (hooks[event] as? [[String: Any]] ?? []).contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains { isManaged($0, hookPath: hookPath) }
            }
        }
    }

    private static func isManaged(_ handler: [String: Any], hookPath: String) -> Bool {
        handler["type"] as? String == "command" && handler["command"] as? String == command(hookPath: hookPath)
    }

    public static func update(at url: URL = settingsURL, hookPath: String, install: Bool) throws {
        let fm = FileManager.default
        let before = fm.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        let after = try edit(before, hookPath: hookPath, install: install)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Preserve concurrent external edits rather than replacing a newer configuration.
        let current = fm.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        guard current == before else { throw CocoaError(.fileWriteUnknown) }
        try after.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
