import Foundation

/// Codex CLI: `~/.codex/hooks.json`, the same shape as Claude's settings.
/// Codex records hook trust in `~/.codex/config.toml` under
/// `[hooks.state."<file>:<event>:<groupIndex>:<hookIndex>"]`, keyed by
/// position, so CodexWave's group is always appended last and other groups
/// never move. The pre-1.5 root `notify` setting is reported separately so the
/// two paths can coexist until the user removes the old one.
public struct CodexIntegration: HookIntegration {
    public let id = IntegrationID.codex
    public let configurationDescription = "~/.codex/hooks.json"
    public let setupNote = "Open Codex and run /hooks to trust the CodexWave hook. Trust is recorded against the hook's hash."
    public var hooksURL: URL
    /// Debug builds may install a development helper once the user confirmed it.
    public var confirmedDevelopmentBuild = false

    public static var defaultHooksURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/hooks.json")
    }
    public static let editor = ClaudeStyleHooksEditor(source: .codex, events: CodexHookTranslator.events)

    public init(hooksURL: URL = CodexIntegration.defaultHooksURL) { self.hooksURL = hooksURL }

    private var file: ManagedConfigFile { ManagedConfigFile(url: hooksURL) }

    public func status(hookPath: String) -> InstallStatus {
        ManagedHooksInstaller.status(file: file, editor: Self.editor, hookPath: hookPath)
    }

    public func install(hookPath: String) throws -> Bool {
        try ManagedHooksInstaller.install(file: file, editor: Self.editor, hookPath: hookPath,
                                          confirmedDevelopmentBuild: confirmedDevelopmentBuild)
    }

    public func remove(hookPath: String) throws -> Bool {
        try ManagedHooksInstaller.remove(file: file, editor: Self.editor, hookPath: hookPath)
    }

    /// The legacy `notify` setting in `config.toml`. Removal through
    /// `CodexNotifyHook.removingInstall`/`restoringInstall` is offered only for
    /// `.ownedByCodexWave`; a chain built by another tool is left to that tool.
    public func legacyNotifyStatus(configText: String?, hookPath: String) -> LegacyNotifyStatus {
        CodexNotifyHook.legacyNotifyStatus(configText: configText, hookPath: hookPath)
    }
}
