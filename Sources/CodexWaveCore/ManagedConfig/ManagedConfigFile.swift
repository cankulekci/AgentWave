import Foundation

/// Installation state of one integration's configuration.
public enum InstallStatus: Equatable, Sendable {
    case notInstalled
    case installed
    case needsUpdate
    /// Something CodexWave does not own occupies the location; it is left unchanged.
    case conflict(String)
    /// The integration cannot be installed on this Mac (tool missing, config unreadable).
    case unavailable(String)

    public var title: String {
        switch self {
        case .notInstalled: return "Not installed"
        case .installed: return "Installed"
        case .needsUpdate: return "Update available"
        case .conflict: return "Existing file left unchanged"
        case .unavailable: return "Unavailable"
        }
    }

    public var isInstalled: Bool { self == .installed || self == .needsUpdate }
}

public enum ManagedConfigError: LocalizedError, Equatable, Sendable {
    case corrupt(String)
    case concurrentEdit
    case conflict(String)
    case developmentBuild(String)

    public var errorDescription: String? {
        switch self {
        case .corrupt(let what): return "\(what) could not be parsed. CodexWave left it unchanged."
        case .concurrentEdit: return "The file changed while CodexWave was editing it. Nothing was written; try again."
        case .conflict(let what): return "\(what) already exists and is not managed by CodexWave. It was left unchanged."
        case .developmentBuild(let path):
            return "CodexWave is running from \(path). Install the app in /Applications before installing hooks, so they keep working."
        }
    }
}

/// Read, edit, compare, write. The write is refused when the file changed
/// between the read and the write, so a concurrent external edit survives.
public struct ManagedConfigFile: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func read() throws -> Data? {
        FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
    }

    public func readText() throws -> String? {
        guard let data = try read() else { return nil }
        guard let text = String(data: data, encoding: .utf8) else { throw ManagedConfigError.corrupt(url.lastPathComponent) }
        return text
    }

    public func commit(before: Data?, after: Data) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let current = try read()
        guard current == before else { throw ManagedConfigError.concurrentEdit }
        if current == after { return }
        try after.write(to: url, options: .atomic)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func remove(expecting before: Data) throws {
        let current = try read()
        guard current == before else { throw ManagedConfigError.concurrentEdit }
        try FileManager.default.removeItem(at: url)
    }

    /// Applies `transform` to the current contents and commits the result.
    public func update(_ transform: (Data?) throws -> Data?) throws {
        let before = try read()
        guard let after = try transform(before) else {
            if let before { try remove(expecting: before) }
            return
        }
        try commit(before: before, after: after)
    }
}

/// Decides whether a hook command belongs to CodexWave. Ownership survives
/// moving the app: any `…/CodexWave.app/Contents/MacOS/codexwave-hook` path
/// with CodexWave's own argument shape is ours.
public enum OwnershipMatcher {
    public static let helperPathSuffix = "CodexWave.app/Contents/MacOS/codexwave-hook"

    public static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    public static func command(hookPath: String, source: IntegrationID, event: String? = nil) -> String {
        var command = "\(shellQuote(hookPath)) event --source \(source.rawValue)"
        if let event { command += " --event \(event)" }
        return command
    }

    public static func owns(command: String, hookPath: String) -> Bool {
        guard let (executable, rest) = split(command) else { return false }
        let ours = executable == hookPath || executable.hasSuffix(helperPathSuffix)
        guard ours else { return false }
        let arguments = rest.split(separator: " ").map(String.init)
        if arguments.isEmpty || arguments == ["--claude"] { return true }
        return arguments.count >= 3 && arguments[0] == "event" && arguments[1] == "--source"
    }

    /// Splits a shell command into its (unquoted) executable and the remaining text.
    static func split(_ command: String) -> (String, String)? {
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.first == "'" {
            var executable = ""
            var index = trimmed.index(after: trimmed.startIndex)
            while index < trimmed.endIndex {
                let character = trimmed[index]
                if character == "'" {
                    let next = trimmed.index(after: index)
                    if trimmed[next...].hasPrefix("\\''") {
                        executable.append("'")
                        index = trimmed.index(next, offsetBy: 3)
                        continue
                    }
                    return (executable, String(trimmed[next...]).trimmingCharacters(in: .whitespaces))
                }
                executable.append(character)
                index = trimmed.index(after: index)
            }
            return nil
        }
        if let space = trimmed.firstIndex(of: " ") {
            return (String(trimmed[..<space]), String(trimmed[space...]).trimmingCharacters(in: .whitespaces))
        }
        return (trimmed, "")
    }
}

/// Hooks must point at an installed copy of the app, or they stop working
/// the moment a development build directory is cleaned.
public enum HookPathPolicy {
    public enum Verdict: Equatable, Sendable {
        case installedApp
        case developmentBuild
    }

    public static let installedPrefix = "/Applications/CodexWave.app/"

    public static func verdict(hookPath: String) -> Verdict {
        hookPath.hasPrefix(installedPrefix) ? .installedApp : .developmentBuild
    }

    /// Release builds refuse; debug builds leave the decision to the caller's confirmation.
    public static func validateForInstall(hookPath: String, confirmedDevelopmentBuild: Bool = false) throws {
        guard verdict(hookPath: hookPath) == .developmentBuild else { return }
        #if DEBUG
        if confirmedDevelopmentBuild { return }
        #endif
        throw ManagedConfigError.developmentBuild(URL(fileURLWithPath: hookPath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path)
    }
}
