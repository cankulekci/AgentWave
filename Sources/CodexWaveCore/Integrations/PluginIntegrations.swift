import Foundation

/// The integrations CodexWave installs as whole plugin files it owns
/// (identified by a marker line), as opposed to entries edited into a
/// shared hooks file.
public enum PluginIntegrations {
    public static let all: [any HookIntegration] = [
        PiIntegration(), OMPIntegration(), OpenCodeIntegration(), HermesIntegration(), PaseoIntegration()
    ]

    /// The status of an integration made of several managed files: every file
    /// current is installed, any foreign file is a conflict, nothing present is
    /// not installed, anything else needs an update.
    static func combine(_ statuses: [InstallStatus]) -> InstallStatus {
        if let conflict = statuses.first(where: { if case .conflict = $0 { return true } else { return false } }) { return conflict }
        if let unavailable = statuses.first(where: { if case .unavailable = $0 { return true } else { return false } }) { return unavailable }
        if statuses.allSatisfy({ $0 == .installed }) { return .installed }
        if statuses.allSatisfy({ $0 == .notInstalled }) { return .notInstalled }
        return .needsUpdate
    }

    /// Reads one managed file and classifies it against the rendered template.
    static func status(of url: URL, file: ManagedWholeFile, expected: String) -> InstallStatus {
        guard let data = try? ManagedConfigFile(url: url).read() else { return .notInstalled }
        guard let text = String(data: data, encoding: .utf8) else { return .conflict(url.lastPathComponent) }
        return file.status(contents: text, expected: expected)
    }

    /// Removes a plugin directory once CodexWave's files are gone, but only when nothing else is left in it.
    static func removeDirectoryIfEmpty(_ directory: URL) {
        let fm = FileManager.default
        guard let contents = try? fm.contentsOfDirectory(atPath: directory.path) else { return }
        let remaining = contents.filter { $0 != ".DS_Store" && !$0.hasPrefix("__pycache__") }
        guard remaining.isEmpty else { return }
        for name in contents { try? fm.removeItem(at: directory.appendingPathComponent(name)) }
        try? fm.removeItem(at: directory)
    }

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
}
