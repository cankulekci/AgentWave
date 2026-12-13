import Foundation

/// OpenCode loads user plugins from ~/.config/opencode/plugins.
public struct OpenCodeIntegration: HookIntegration {
    public static let fileName = "codexwave.ts"
    public static var defaultURL: URL {
        PluginIntegrations.home.appendingPathComponent(".config/opencode/plugins", isDirectory: true)
            .appendingPathComponent(fileName)
    }
    static let file = ManagedWholeFile(marker: OpenCodePluginTemplate.marker)

    public let id = IntegrationID.opencode
    public let configurationDescription = "~/.config/opencode/plugins/codexwave.ts"
    public let setupNote = "Restart OpenCode."
    public var url: URL

    public init(url: URL = OpenCodeIntegration.defaultURL) { self.url = url }

    public static func source(hookPath: String) -> String { OpenCodePluginTemplate.source(hookPath: hookPath) }

    public func status(hookPath: String) -> InstallStatus {
        PluginIntegrations.status(of: url, file: Self.file, expected: Self.source(hookPath: hookPath))
    }

    public func install(hookPath: String) throws -> Bool {
        try Self.file.install(at: url, contents: Self.source(hookPath: hookPath))
    }

    public func remove(hookPath: String) throws -> Bool {
        try Self.file.remove(at: url)
    }
}
