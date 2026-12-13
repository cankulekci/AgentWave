import Foundation

/// Grok Build Desktop and the legacy Cursor CLI share the user-level hooks file.
public struct CursorIntegration: HookIntegration {
    public let id = IntegrationID.cursor
    public let configurationDescription = "~/.cursor/hooks.json"
    public let setupNote = "Start a task in Grok Build Desktop."
    public var hooksURL: URL

    public static var defaultHooksURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor/hooks.json")
    }

    public static let editor = CursorHooksEditor(events: CursorHookTranslator.events)

    public init(hooksURL: URL = CursorIntegration.defaultHooksURL) { self.hooksURL = hooksURL }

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
