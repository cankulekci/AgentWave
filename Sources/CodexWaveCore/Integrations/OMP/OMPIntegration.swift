import Foundation

/// oh-my-pi: a managed extension file at `~/.omp/agent/extensions/codexwave.ts`.
public struct OMPIntegration: HookIntegration {
    public static let fileName = "codexwave.ts"
    public static var defaultURL: URL {
        PluginIntegrations.home
            .appendingPathComponent(".omp", isDirectory: true)
            .appendingPathComponent("agent", isDirectory: true)
            .appendingPathComponent("extensions", isDirectory: true)
            .appendingPathComponent(fileName)
    }
    static let file = ManagedWholeFile(marker: OMPPluginTemplate.marker)

    public let id = IntegrationID.omp
    public let configurationDescription = "~/.omp/agent/extensions/codexwave.ts"
    public let setupNote = "Restart open omp sessions so they load the extension."
    public var url: URL

    public init(url: URL = OMPIntegration.defaultURL) { self.url = url }

    public static func source(hookPath: String) -> String { OMPPluginTemplate.source(hookPath: hookPath) }

    public func status(hookPath: String) -> InstallStatus {
        PluginIntegrations.status(of: url, file: Self.file, expected: Self.source(hookPath: hookPath))
    }

    @discardableResult
    public func install(hookPath: String) throws -> Bool {
        try Self.file.install(at: url, contents: Self.source(hookPath: hookPath))
    }

    @discardableResult
    public func remove(hookPath: String) throws -> Bool {
        try Self.file.remove(at: url)
    }
}
