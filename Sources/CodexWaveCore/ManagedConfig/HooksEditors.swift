import Foundation

/// Claude-shaped hook maps, shared by Claude Code, Codex (`hooks.json`) and Grok:
/// `{"hooks": {"<Event>": [{"matcher"?: "...", "hooks": [{"type": "command", "command": "...", "timeout": 3}]}]}}`.
/// CodexWave's group is always appended last and only CodexWave's handlers are
/// ever removed, so other tools' hooks and their position-based trust records
/// stay valid.
public struct ClaudeStyleHooksEditor: Sendable {
    public var source: IntegrationID
    public var events: [String]
    public var matchers: [String: String]
    public var timeout: Int

    public init(source: IntegrationID, events: [String], matchers: [String: String] = [:], timeout: Int = 3) {
        self.source = source
        self.events = events
        self.matchers = matchers
        self.timeout = timeout
    }

    public func command(hookPath: String) -> String {
        OwnershipMatcher.command(hookPath: hookPath, source: source)
    }

    public func status(_ data: Data?, hookPath: String) -> InstallStatus {
        guard let data else { return .notInstalled }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .conflict("unreadable JSON") }
        guard let hooks = root["hooks"] as? [String: Any] else { return .notInstalled }
        let expected = command(hookPath: hookPath)
        var owned = 0
        var current = 0
        for event in events {
            let handlers = (hooks[event] as? [[String: Any]] ?? []).flatMap { $0["hooks"] as? [[String: Any]] ?? [] }
            let ours = handlers.filter { isOwned($0, hookPath: hookPath) }
            if !ours.isEmpty { owned += 1 }
            if ours.contains(where: { $0["command"] as? String == expected }), group(for: event, in: hooks, expected: expected) {
                current += 1
            }
        }
        let foreignOwned = hooks.values.contains { value in
            (value as? [[String: Any]] ?? []).contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains { isOwned($0, hookPath: hookPath) }
            }
        }
        if current == events.count, owned == events.count { return .installed }
        if owned > 0 || foreignOwned { return .needsUpdate }
        return .notInstalled
    }

    private func group(for event: String, in hooks: [String: Any], expected: String) -> Bool {
        (hooks[event] as? [[String: Any]] ?? []).contains { group in
            guard (group["hooks"] as? [[String: Any]] ?? []).contains(where: { $0["command"] as? String == expected }) else { return false }
            return (group["matcher"] as? String) == matchers[event]
        }
    }

    public func edit(_ data: Data?, hookPath: String, install: Bool) throws -> Data {
        var root: [String: Any] = [:]
        if let data {
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ManagedConfigError.corrupt("The hooks file")
            }
            root = parsed
        }
        if root["hooks"] != nil && !(root["hooks"] is [String: Any]) { throw ManagedConfigError.corrupt("The hooks file") }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        // Strip CodexWave's handlers from every event, including events we no longer register.
        for (event, value) in hooks {
            guard value is [[String: Any]] else { throw ManagedConfigError.corrupt("The hooks file") }
            let groups = try (value as? [[String: Any]] ?? []).compactMap { group -> [String: Any]? in
                guard let handlers = group["hooks"] as? [[String: Any]] else { throw ManagedConfigError.corrupt("The hooks file") }
                let remaining = handlers.filter { !isOwned($0, hookPath: hookPath) }
                if remaining.isEmpty && !handlers.isEmpty { return nil }
                var copy = group
                copy["hooks"] = remaining
                return copy
            }
            if groups.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = groups }
        }
        if install {
            for event in events {
                var groups = hooks[event] as? [[String: Any]] ?? []
                var group: [String: Any] = ["hooks": [["type": "command", "command": command(hookPath: hookPath), "timeout": timeout]]]
                if let matcher = matchers[event] { group["matcher"] = matcher }
                groups.append(group)
                hooks[event] = groups
            }
        }
        if hooks.isEmpty { root.removeValue(forKey: "hooks") } else { root["hooks"] = hooks }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    func isOwned(_ handler: [String: Any], hookPath: String) -> Bool {
        handler["type"] as? String == "command"
            && (handler["command"] as? String).map { OwnershipMatcher.owns(command: $0, hookPath: hookPath) } == true
    }
}

/// Cursor's flat format: `{"version": 1, "hooks": {"<event>": [{"command": "..."}]}}`.
public struct CursorHooksEditor: Sendable {
    public var events: [String]
    public init(events: [String]) { self.events = events }

    public func command(hookPath: String) -> String { OwnershipMatcher.command(hookPath: hookPath, source: .cursor) }

    public func status(_ data: Data?, hookPath: String) -> InstallStatus {
        guard let data else { return .notInstalled }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .conflict("unreadable JSON") }
        let hooks = root["hooks"] as? [String: Any] ?? [:]
        let expected = command(hookPath: hookPath)
        var current = Set<String>()
        var owned = 0
        for (event, value) in hooks {
            for entry in value as? [[String: Any]] ?? [] {
                guard let command = entry["command"] as? String, OwnershipMatcher.owns(command: command, hookPath: hookPath) else { continue }
                owned += 1
                if command == expected, events.contains(event) { current.insert(event) }
            }
        }
        if current.count == events.count, owned == events.count { return .installed }
        return owned > 0 ? .needsUpdate : .notInstalled
    }

    public func edit(_ data: Data?, hookPath: String, install: Bool) throws -> Data {
        var root: [String: Any] = ["version": 1]
        if let data {
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ManagedConfigError.corrupt("~/.cursor/hooks.json")
            }
            root = parsed
            if root["version"] == nil { root["version"] = 1 }
        }
        if root["hooks"] != nil && !(root["hooks"] is [String: Any]) { throw ManagedConfigError.corrupt("~/.cursor/hooks.json") }
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for (event, value) in hooks {
            guard let entries = value as? [[String: Any]] else { throw ManagedConfigError.corrupt("~/.cursor/hooks.json") }
            let remaining = entries.filter { entry in
                !((entry["command"] as? String).map { OwnershipMatcher.owns(command: $0, hookPath: hookPath) } ?? false)
            }
            if remaining.isEmpty { hooks.removeValue(forKey: event) } else { hooks[event] = remaining }
        }
        if install {
            for event in events {
                var entries = hooks[event] as? [[String: Any]] ?? []
                entries.append(["command": command(hookPath: hookPath)])
                hooks[event] = entries
            }
        }
        root["hooks"] = hooks
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

/// Antigravity's format keyed by hook name:
/// `{"codexwave": {"enabled": true, "PreInvocation": [{"command": "...", "timeout": 3}], ...}}`.
/// The key is the ownership marker; other names are never touched.
public struct AntigravityHooksEditor: Sendable {
    public static let hookName = "codexwave"
    public var events: [String]
    public var timeout: Int
    public init(events: [String], timeout: Int = 3) {
        self.events = events
        self.timeout = timeout
    }

    public func command(hookPath: String, event: String) -> String {
        OwnershipMatcher.command(hookPath: hookPath, source: .antigravity, event: event)
    }

    public func status(_ data: Data?, hookPath: String) -> InstallStatus {
        guard let data else { return .notInstalled }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .conflict("unreadable JSON") }
        guard let ours = root[Self.hookName] as? [String: Any] else { return .notInstalled }
        let current = events.allSatisfy { event in
            (ours[event] as? [[String: Any]] ?? []).contains { $0["command"] as? String == command(hookPath: hookPath, event: event) }
        }
        return current && (ours["enabled"] as? Bool ?? true) ? .installed : .needsUpdate
    }

    public func edit(_ data: Data?, hookPath: String, install: Bool) throws -> Data {
        var root: [String: Any] = [:]
        if let data {
            guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw ManagedConfigError.corrupt("~/.gemini/config/hooks.json")
            }
            root = parsed
        }
        if install {
            var ours: [String: Any] = ["enabled": true]
            for event in events {
                ours[event] = [["command": command(hookPath: hookPath, event: event), "timeout": timeout]]
            }
            root[Self.hookName] = ours
        } else {
            root.removeValue(forKey: Self.hookName)
        }
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}

/// A whole file CodexWave owns, identified by its first line.
public struct ManagedWholeFile: Sendable {
    public let marker: String
    /// Markers written by earlier CodexWave versions; such files are ours and get updated.
    public let legacyMarkers: [String]
    public init(marker: String, legacyMarkers: [String] = []) {
        self.marker = marker
        self.legacyMarkers = legacyMarkers
    }

    public func isManaged(_ contents: String) -> Bool {
        contents.contains(marker) || legacyMarkers.contains { contents.contains($0) }
    }

    public func status(contents: String?, expected: String) -> InstallStatus {
        guard let contents else { return .notInstalled }
        guard isManaged(contents) else { return .conflict("existing file") }
        return contents == expected ? .installed : .needsUpdate
    }

    @discardableResult
    public func install(at url: URL, contents: String, fileManager: FileManager = .default) throws -> Bool {
        let file = ManagedConfigFile(url: url)
        let before = try file.read()
        let existing = before.flatMap { String(data: $0, encoding: .utf8) }
        switch status(contents: existing, expected: contents) {
        case .installed: return false
        case .conflict: throw ManagedConfigError.conflict(url.lastPathComponent)
        default: break
        }
        try file.commit(before: before, after: Data(contents.utf8))
        return true
    }

    @discardableResult
    public func remove(at url: URL, fileManager: FileManager = .default) throws -> Bool {
        let file = ManagedConfigFile(url: url)
        guard let before = try file.read() else { return false }
        guard let existing = String(data: before, encoding: .utf8), isManaged(existing) else {
            throw ManagedConfigError.conflict(url.lastPathComponent)
        }
        try file.remove(expecting: before)
        return true
    }

    /// A double-quoted literal valid in JavaScript, TypeScript and Python. Slashes
    /// are left unescaped: `\/` means "/" in JSON and JavaScript, but Python keeps
    /// the backslash, which would make the helper path unreachable.
    public static func javascriptStringLiteral(_ value: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        guard let data = try? encoder.encode(value), let literal = String(data: data, encoding: .utf8) else { return "\"\"" }
        return literal
    }

    public static func pythonStringLiteral(_ value: String) -> String { javascriptStringLiteral(value) }
}
