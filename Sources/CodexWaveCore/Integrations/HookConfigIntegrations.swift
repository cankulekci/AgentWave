import Foundation

/// Every integration installed by editing a hooks configuration file. The
/// order is the order shown on the Agents screen.
public enum HookConfigIntegrations {
    public static let all: [any HookIntegration] = [
        ClaudeIntegration(), CodexIntegration(), CursorIntegration(), GrokIntegration(), AntigravityIntegration()
    ]
}

/// The common surface of the hooks-file editors, so one installer can drive
/// Codex, Cursor and Antigravity through `ManagedConfigFile`.
protocol ManagedHooksEditor: Sendable {
    func status(_ data: Data?, hookPath: String) -> InstallStatus
    func edit(_ data: Data?, hookPath: String, install: Bool) throws -> Data
}

extension ClaudeStyleHooksEditor: ManagedHooksEditor {}
extension CursorHooksEditor: ManagedHooksEditor {}
extension AntigravityHooksEditor: ManagedHooksEditor {}

/// Read, edit, compare, commit. Every write goes through `ManagedConfigFile`,
/// so a concurrent external edit is refused rather than overwritten.
enum ManagedHooksInstaller {
    static func status(file: ManagedConfigFile, editor: some ManagedHooksEditor, hookPath: String) -> InstallStatus {
        let data: Data?
        do { data = try file.read() } catch { return .unavailable("\(file.url.lastPathComponent) could not be read.") }
        return editor.status(data, hookPath: hookPath)
    }

    /// Validates the hook path first so the Agents screen can show the reason
    /// a development build is refused.
    static func install(file: ManagedConfigFile, editor: some ManagedHooksEditor, hookPath: String, confirmedDevelopmentBuild: Bool) throws -> Bool {
        try HookPathPolicy.validateForInstall(hookPath: hookPath, confirmedDevelopmentBuild: confirmedDevelopmentBuild)
        let before = try file.read()
        guard editor.status(before, hookPath: hookPath) != .installed else { return false }
        let after = try editor.edit(before, hookPath: hookPath, install: true)
        try file.commit(before: before, after: after)
        return true
    }

    static func remove(file: ManagedConfigFile, editor: some ManagedHooksEditor, hookPath: String) throws -> Bool {
        guard let before = try file.read() else { return false }
        guard editor.status(before, hookPath: hookPath) != .notInstalled else { return false }
        let after = try editor.edit(before, hookPath: hookPath, install: false)
        try file.commit(before: before, after: after)
        return true
    }
}
