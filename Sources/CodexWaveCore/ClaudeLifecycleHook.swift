import Foundation

/// Claude Code integration: `~/.claude/settings.json` hooks that run
/// `codexwave-hook event --source claude`.
public enum ClaudeLifecycleHook {
    public static var settingsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/settings.json")
    }
    public static let events = ClaudeHookTranslator.events
    public static let editor = ClaudeStyleHooksEditor(
        source: .claude, events: events, matchers: ["Notification": ClaudeHookTranslator.notificationMatcher])

    /// Raw schema-2 JSON for a Claude hook payload, or nil when the event is not tracked.
    public static func translatedPayload(_ input: [String: Any], processID: Int32) -> String? {
        guard let raw = ClaudeHookTranslator.translate(input, context: HookContext(source: .claude, processID: processID)),
              let data = try? JSONSerialization.data(withJSONObject: raw, options: .sortedKeys) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func command(hookPath: String) -> String { editor.command(hookPath: hookPath) }

    public static func edit(_ data: Data?, hookPath: String, install: Bool) throws -> Data {
        try editor.edit(data, hookPath: hookPath, install: install)
    }

    public static func status(_ data: Data?, hookPath: String) -> InstallStatus { editor.status(data, hookPath: hookPath) }

    public static func isInstalled(_ data: Data?, hookPath: String) -> Bool { status(data, hookPath: hookPath) == .installed }

    public static func update(at url: URL = settingsURL, hookPath: String, install: Bool) throws {
        let file = ManagedConfigFile(url: url)
        let before = try file.read()
        let after = try edit(before, hookPath: hookPath, install: install)
        try file.commit(before: before, after: after)
    }
}
