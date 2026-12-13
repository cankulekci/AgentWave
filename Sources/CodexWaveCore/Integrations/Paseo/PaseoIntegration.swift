import Foundation

/// Paseo: a managed plugin directory at `~/.paseo/plugins/codexwave/` holding
/// `paseo-plugin.json` (owned when its id is `codexwave`) and `index.server.ts`
/// (owned by its marker line). Paseo loads directory plugins only after
/// `paseo plugin install <dir>`, so the setup note asks for that step.
public struct PaseoIntegration: HookIntegration {
    public static let manifestFileName = "paseo-plugin.json"
    public static let sourceFileName = "index.server.ts"
    public static var defaultDirectory: URL {
        let home = ProcessInfo.processInfo.environment["PASEO_HOME"].map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            ?? PluginIntegrations.home.appendingPathComponent(".paseo", isDirectory: true)
        return home
            .appendingPathComponent("plugins", isDirectory: true)
            .appendingPathComponent(PaseoPluginTemplate.pluginID, isDirectory: true)
    }
    static let sourceFile = ManagedWholeFile(marker: PaseoPluginTemplate.marker)
    static let manifestFile = ManagedWholeFile(marker: PaseoPluginTemplate.manifestMarker)

    public let id = IntegrationID.paseo
    public let configurationDescription = "~/.paseo/plugins/codexwave/"
    public let setupNote = "Run `paseo plugin install ~/.paseo/plugins/codexwave` once, then enable or reload the plugin in Paseo's Settings → Plugins."
    public var directory: URL

    public init(directory: URL = PaseoIntegration.defaultDirectory) { self.directory = directory }

    public var manifestURL: URL { directory.appendingPathComponent(Self.manifestFileName) }
    public var sourceURL: URL { directory.appendingPathComponent(Self.sourceFileName) }

    public static func source(hookPath: String) -> String { PaseoPluginTemplate.source(hookPath: hookPath) }
    public static func manifest() -> String { PaseoPluginTemplate.manifest() }

    public func status(hookPath: String) -> InstallStatus {
        PluginIntegrations.combine([
            PluginIntegrations.status(of: sourceURL, file: Self.sourceFile, expected: Self.source(hookPath: hookPath)),
            PluginIntegrations.status(of: manifestURL, file: Self.manifestFile, expected: Self.manifest())
        ])
    }

    @discardableResult
    public func install(hookPath: String) throws -> Bool {
        if case .conflict(let what) = status(hookPath: hookPath) { throw ManagedConfigError.conflict(what) }
        let wroteManifest = try Self.manifestFile.install(at: manifestURL, contents: Self.manifest())
        let wroteSource = try Self.sourceFile.install(at: sourceURL, contents: Self.source(hookPath: hookPath))
        return wroteManifest || wroteSource
    }

    @discardableResult
    public func remove(hookPath: String) throws -> Bool {
        if case .conflict(let what) = status(hookPath: hookPath) { throw ManagedConfigError.conflict(what) }
        let removedSource = try Self.sourceFile.remove(at: sourceURL)
        let removedManifest = try Self.manifestFile.remove(at: manifestURL)
        if removedSource || removedManifest { PluginIntegrations.removeDirectoryIfEmpty(directory) }
        return removedSource || removedManifest
    }
}
