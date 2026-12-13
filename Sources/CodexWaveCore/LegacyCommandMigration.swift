import Foundation

/// Removes every trace of the retired terminal-command integration from
/// persisted state. Each step is per-record: unrelated agents, profiles,
/// history entries, and files are left untouched.
public enum LegacyCommandMigration {
    public static let retiredAgentID = "command"
    public static let retiredDisplayName = "Command"
    public static let helperPathSuffix = "CodexWave.app/Contents/MacOS/codexwave-hook"

    public static func enabledAgents(filtering saved: [String]) -> [String] {
        saved.filter { $0 != retiredAgentID }
    }

    public static func profiles(filtering saved: [String: SignalProfile]) -> [String: SignalProfile] {
        saved.filter { !$0.key.hasPrefix(retiredAgentID + ".") }
    }

    public static func history(filtering records: [CompletionRecord]) -> [CompletionRecord] {
        records.filter { record in
            record.detail != "\(retiredDisplayName) notification"
                && !record.detail.hasPrefix("\(retiredDisplayName) · ")
                && record.detail != retiredDisplayName
        }
    }

    /// The old `~/.local/bin/codexwave` link is removed only when it points at
    /// a CodexWave helper. Anything else at that path belongs to the user.
    public static func shouldRemoveHelperLink(target: String?) -> Bool {
        guard let target else { return false }
        return target.hasSuffix(helperPathSuffix)
    }

    public static func removeHelperLink(at url: URL, fileManager fm: FileManager = .default) {
        guard let target = try? fm.destinationOfSymbolicLink(atPath: url.path),
              shouldRemoveHelperLink(target: target) else { return }
        try? fm.removeItem(at: url)
    }

    public static func isRetiredStateFileName(_ name: String) -> Bool {
        name.hasPrefix("active-\(retiredAgentID)-") && name.hasSuffix(".json")
    }
}
