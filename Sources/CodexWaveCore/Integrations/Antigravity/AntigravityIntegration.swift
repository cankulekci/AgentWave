import Foundation

/// Antigravity keeps its hooks under a named entry in the shared hooks file.
public struct AntigravityIntegration: HookIntegration {
    public let id = IntegrationID.antigravity
    public let configurationDescription = "~/.gemini/config/hooks.json"
    public let setupNote = "Restart open Antigravity (agy) sessions."
    public var hooksURL: URL

    public static var defaultHooksURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/config/hooks.json")
    }

    public static let editor = AntigravityHooksEditor(events: AntigravityHookTranslator.events)

    public init(hooksURL: URL = AntigravityIntegration.defaultHooksURL) { self.hooksURL = hooksURL }

    private var file: ManagedConfigFile { ManagedConfigFile(url: hooksURL) }

    public func status(hookPath: String) -> InstallStatus {
        ManagedHooksInstaller.status(file: file, editor: Self.editor, hookPath: hookPath)
    }

    public func install(hookPath: String) throws -> Bool {
        try ManagedHooksInstaller.install(file: file, editor: Self.editor, hookPath: hookPath,
                                          confirmedDevelopmentBuild: false)
    }

    public func remove(hookPath: String) throws -> Bool {
        try ManagedHooksInstaller.remove(file: file, editor: Self.editor, hookPath: hookPath)
    }
}
