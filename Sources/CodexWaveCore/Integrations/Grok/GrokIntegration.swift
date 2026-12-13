import Foundation

/// Grok: a dedicated file `~/.grok/hooks/codexwave.json` that is wholly
/// CodexWave's. Grok loads every file in that directory, so other tools keep
/// their own files and removal simply deletes ours. A file at our path that
/// contains anything else is reported as a conflict and never touched.
public struct GrokIntegration: HookIntegration {
    public let id = IntegrationID.grok
    public let configurationDescription = "~/.grok/hooks/codexwave.json"
    public let setupNote = "Start a task in the Grok Build Terminal. Global hooks are trusted automatically."
    public var hooksURL: URL
    public var confirmedDevelopmentBuild = false

    public static var defaultHooksURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok/hooks/codexwave.json")
    }
    public static let editor = ClaudeStyleHooksEditor(
        source: .grok, events: GrokHookTranslator.events, matchers: ["Notification": GrokHookTranslator.notificationMatcher])

    public init(hooksURL: URL = GrokIntegration.defaultHooksURL) { self.hooksURL = hooksURL }

    private var file: ManagedConfigFile { ManagedConfigFile(url: hooksURL) }

    public func status(hookPath: String) -> InstallStatus {
        let data: Data?
        do { data = try file.read() } catch { return .unavailable("\(hooksURL.lastPathComponent) could not be read.") }
        guard let data else { return .notInstalled }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .conflict("unreadable JSON") }
        guard Self.isWhollyOurs(root, hookPath: hookPath) else { return .conflict(hooksURL.lastPathComponent) }
        return Self.editor.status(data, hookPath: hookPath)
    }

    public func install(hookPath: String) throws -> Bool {
        try HookPathPolicy.validateForInstall(hookPath: hookPath, confirmedDevelopmentBuild: confirmedDevelopmentBuild)
        let before = try file.read()
        if let before {
            guard let root = try? JSONSerialization.jsonObject(with: before) as? [String: Any] else {
                throw ManagedConfigError.corrupt(hooksURL.lastPathComponent)
            }
            guard Self.isWhollyOurs(root, hookPath: hookPath) else { throw ManagedConfigError.conflict(hooksURL.lastPathComponent) }
            if Self.editor.status(before, hookPath: hookPath) == .installed { return false }
        }
        // The file holds nothing but CodexWave's hooks, so it is rebuilt from an empty root.
        let after = try Self.editor.edit(nil, hookPath: hookPath, install: true)
        try file.commit(before: before, after: after)
        return true
    }

    public func remove(hookPath: String) throws -> Bool {
        guard let before = try file.read() else { return false }
        guard let root = try? JSONSerialization.jsonObject(with: before) as? [String: Any] else {
            throw ManagedConfigError.corrupt(hooksURL.lastPathComponent)
        }
        guard Self.isWhollyOurs(root, hookPath: hookPath) else { throw ManagedConfigError.conflict(hooksURL.lastPathComponent) }
        try file.remove(expecting: before)
        return true
    }

    /// True when every handler in the file is a CodexWave command and nothing
    /// else lives beside the `hooks` map.
    static func isWhollyOurs(_ root: [String: Any], hookPath: String) -> Bool {
        guard root.keys.allSatisfy({ $0 == "hooks" }) else { return false }
        guard let hooks = root["hooks"] else { return true }
        guard let hooks = hooks as? [String: Any] else { return false }
        for (_, value) in hooks {
            guard let groups = value as? [[String: Any]] else { return false }
            for group in groups {
                guard let handlers = group["hooks"] as? [[String: Any]], !handlers.isEmpty else { return false }
                guard handlers.allSatisfy({ editor.isOwned($0, hookPath: hookPath) }) else { return false }
            }
        }
        return true
    }
}
