import Foundation

public enum PiHookInstallStatus: Equatable, Sendable {
    case notInstalled
    case installed
    case needsUpdate
    case conflict

    init(_ status: InstallStatus) {
        switch status {
        case .notInstalled: self = .notInstalled
        case .installed: self = .installed
        case .needsUpdate: self = .needsUpdate
        case .conflict, .unavailable: self = .conflict
        }
    }
}

public enum PiHookEditError: LocalizedError, Equatable, Sendable {
    case existingFileNotManaged

    public var errorDescription: String? {
        switch self {
        case .existingFileNotManaged:
            return "The Pi extension file already exists and is not managed by CodexWave. It was left unchanged."
        }
    }
}

/// Compatibility surface over `PiIntegration` / `PiPluginTemplate`. New code
/// should use `PiIntegration` directly.
public enum PiLifecycleHook {
    public static let fileName = PiIntegration.fileName

    public static var defaultExtensionURL: URL { PiIntegration.defaultURL }

    public static func source(hookPath: String) -> String { PiPluginTemplate.source(hookPath: hookPath) }

    public static func status(contents: String?, hookPath: String) -> PiHookInstallStatus {
        PiHookInstallStatus(PiIntegration.file.status(contents: contents, expected: source(hookPath: hookPath)))
    }

    @discardableResult
    public static func install(
        at url: URL = defaultExtensionURL,
        hookPath: String,
        fileManager: FileManager = .default
    ) throws -> Bool {
        do {
            return try PiIntegration(url: url).install(hookPath: hookPath)
        } catch ManagedConfigError.conflict {
            throw PiHookEditError.existingFileNotManaged
        }
    }

    @discardableResult
    public static func remove(
        at url: URL = defaultExtensionURL,
        fileManager: FileManager = .default
    ) throws -> Bool {
        do {
            return try PiIntegration(url: url).remove(hookPath: "")
        } catch ManagedConfigError.conflict {
            throw PiHookEditError.existingFileNotManaged
        }
    }
}
