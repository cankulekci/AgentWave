import Foundation

/// An integration that is installed by editing a configuration file or
/// writing a plugin, and whose events arrive through the mailbox.
public protocol HookIntegration: Sendable {
    var id: IntegrationID { get }
    /// Where the integration lives, for the Agents screen (for example `~/.codex/hooks.json`).
    var configurationDescription: String { get }
    /// What the user must do after installing (restart sessions, trust the hook, …).
    var setupNote: String { get }
    func status(hookPath: String) -> InstallStatus
    /// Installs or updates. Returns true when something was written.
    @discardableResult func install(hookPath: String) throws -> Bool
    /// Removes only CodexWave's own entries. Returns true when something was written.
    @discardableResult func remove(hookPath: String) throws -> Bool
}

public struct ClaudeIntegration: HookIntegration {
    public let id = IntegrationID.claude
    public let configurationDescription = "~/.claude/settings.json"
    public let setupNote = "Restart open Claude Code sessions so they load the hooks."
    public var settingsURL: URL

    public init(settingsURL: URL = ClaudeLifecycleHook.settingsURL) { self.settingsURL = settingsURL }

    public func status(hookPath: String) -> InstallStatus {
        guard let data = try? ManagedConfigFile(url: settingsURL).read() else { return .notInstalled }
        return ClaudeLifecycleHook.status(data, hookPath: hookPath)
    }

    public func install(hookPath: String) throws -> Bool {
        try HookPathPolicy.validateForInstall(hookPath: hookPath)
        guard status(hookPath: hookPath) != .installed else { return false }
        try ClaudeLifecycleHook.update(at: settingsURL, hookPath: hookPath, install: true)
        return true
    }

    public func remove(hookPath: String) throws -> Bool {
        guard status(hookPath: hookPath) != .notInstalled else { return false }
        try ClaudeLifecycleHook.update(at: settingsURL, hookPath: hookPath, install: false)
        return true
    }
}
