import Foundation

/// Hermes: a managed plugin directory at `~/.hermes/plugins/codexwave/` holding
/// `__init__.py` and `plugin.yaml`. Both files start with the marker line.
public struct HermesIntegration: HookIntegration {
    public static let pluginName = "codexwave"
    public static let sourceFileName = "__init__.py"
    public static let manifestFileName = "plugin.yaml"
    public static var defaultDirectory: URL {
        PluginIntegrations.home
            .appendingPathComponent(".hermes", isDirectory: true)
            .appendingPathComponent("plugins", isDirectory: true)
            .appendingPathComponent(pluginName, isDirectory: true)
    }
    static let file = ManagedWholeFile(marker: HermesPluginTemplate.marker, legacyMarkers: HermesPluginTemplate.legacyMarkers)

    public let id = IntegrationID.hermes
    public let configurationDescription = "~/.hermes/plugins/codexwave/"
    public let setupNote = "Run `hermes plugins enable codexwave` once, then restart Hermes."
    public var directory: URL

    public init(directory: URL = HermesIntegration.defaultDirectory) { self.directory = directory }

    public var sourceURL: URL { directory.appendingPathComponent(Self.sourceFileName) }
    public var manifestURL: URL { directory.appendingPathComponent(Self.manifestFileName) }

    public static func source(hookPath: String) -> String { HermesPluginTemplate.source(hookPath: hookPath) }
    public static func manifest() -> String { HermesPluginTemplate.manifest() }

    public func status(hookPath: String) -> InstallStatus {
        PluginIntegrations.combine([
            PluginIntegrations.status(of: sourceURL, file: Self.file, expected: Self.source(hookPath: hookPath)),
            PluginIntegrations.status(of: manifestURL, file: Self.file, expected: Self.manifest())
        ])
    }

    @discardableResult
    public func install(hookPath: String) throws -> Bool {
        if case .conflict(let what) = status(hookPath: hookPath) { throw ManagedConfigError.conflict(what) }
        let wroteSource = try Self.file.install(at: sourceURL, contents: Self.source(hookPath: hookPath))
        let wroteManifest = try Self.file.install(at: manifestURL, contents: Self.manifest())
        return wroteSource || wroteManifest
    }

    @discardableResult
    public func remove(hookPath: String) throws -> Bool {
        if case .conflict(let what) = status(hookPath: hookPath) { throw ManagedConfigError.conflict(what) }
        let removedSource = try Self.file.remove(at: sourceURL)
        let removedManifest = try Self.file.remove(at: manifestURL)
        if removedSource || removedManifest { PluginIntegrations.removeDirectoryIfEmpty(directory) }
        return removedSource || removedManifest
    }
}
