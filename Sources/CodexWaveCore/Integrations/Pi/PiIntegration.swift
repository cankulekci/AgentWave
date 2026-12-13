import Foundation

/// Pi: a managed extension file at `~/.pi/agent/extensions/codexwave.ts`.
public struct PiIntegration: HookIntegration {
    public static let fileName = "codexwave.ts"
    public static var defaultURL: URL {
        PluginIntegrations.home
            .appendingPathComponent(".pi", isDirectory: true)
            .appendingPathComponent("agent", isDirectory: true)
            .appendingPathComponent("extensions", isDirectory: true)
            .appendingPathComponent(fileName)
    }
    static let legacyMarker = "// CodexWave Pi lifecycle bridge — managed file, version 1"
    static let file = ManagedWholeFile(marker: PiPluginTemplate.marker, legacyMarkers: [legacyMarker])

    public let id = IntegrationID.pi
    public let configurationDescription = "~/.pi/agent/extensions/codexwave.ts"
    public let setupNote = "Restart open Pi sessions so they load the extension."
    public var url: URL

    public init(url: URL = PiIntegration.defaultURL) { self.url = url }

    public static func source(hookPath: String) -> String { PiPluginTemplate.source(hookPath: hookPath) }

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
