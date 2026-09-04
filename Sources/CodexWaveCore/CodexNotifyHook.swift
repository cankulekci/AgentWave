import Foundation

public enum HookInstallStatus: Equatable, Sendable {
    case missingConfig
    case notInstalled
    case installed
    case otherNotify
}

public enum HookEditError: LocalizedError, Equatable, Sendable {
    case replacementConfirmationRequired
    case unsupportedNotifySyntax

    public var errorDescription: String? {
        switch self {
        case .replacementConfirmationRequired:
            return "Another notify command is configured. Confirm replacement before CodexWave changes it."
        case .unsupportedNotifySyntax:
            return "The root notify setting uses unsupported TOML syntax. CodexWave left the config unchanged."
        }
    }
}

public struct HookInstallPlan: Equatable, Sendable {
    public let updatedConfig: String
    public let previousNotify: String?

    public init(updatedConfig: String, previousNotify: String?) {
        self.updatedConfig = updatedConfig
        self.previousNotify = previousNotify
    }
}

public enum CodexNotifyHook {
    public static let executableName = "codexwave-hook"
    public static let pingName = "com.codexwave.CodexWave.notify"
    public static let legacyPayloadFileName = "last-notify.json"
    public static let payloadFilePrefix = "notify-"
    public static let activeStateFilePrefix = "active-"
    public static let backupFileName = "config.toml.codexwave-backup"
    private static let marker = "# CodexWave — local completion signal hook"

    public static var defaultConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex")
            .appendingPathComponent("config.toml")
    }

    public static var applicationSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("CodexWave", isDirectory: true)
    }

    public static var legacyPayloadURL: URL {
        applicationSupportDirectory.appendingPathComponent(legacyPayloadFileName)
    }

    public static var backupConfigURL: URL {
        defaultConfigURL.deletingLastPathComponent().appendingPathComponent(backupFileName)
    }

    public static func makePayloadFileName() -> String {
        "\(payloadFilePrefix)\(UUID().uuidString).json"
    }

    public static func payloadURL(for fileName: String) -> URL? {
        guard fileName == URL(fileURLWithPath: fileName).lastPathComponent,
              fileName.hasPrefix(payloadFilePrefix),
              fileName.hasSuffix(".json") else {
            return nil
        }
        return applicationSupportDirectory.appendingPathComponent(fileName)
    }

    public static func activeStateURL(agent: WatchedAgent, processID: Int32) -> URL? {
        guard agent.usesLifecycleSignals, processID > 0 else { return nil }
        return applicationSupportDirectory
            .appendingPathComponent("\(activeStateFilePrefix)\(agent.rawValue)-\(processID).json")
    }

    public static func isActiveStateFileName(_ fileName: String) -> Bool {
        fileName == URL(fileURLWithPath: fileName).lastPathComponent
            && fileName.hasPrefix(activeStateFilePrefix)
            && fileName.hasSuffix(".json")
    }

    /// Keep hook IPC metadata-only. Assistant text and absolute working paths
    /// never need to cross the process boundary or land on disk.
    public static func sanitizedPayloadData(from json: String) -> Data? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = CodexNotifyEvent.parse(object: object) else {
            return nil
        }

        var sanitized: [String: Any] = ["type": event.type]
        if event.agent != .codex || object["agent"] != nil {
            sanitized["agent"] = event.agent.rawValue
        }
        if let processID = event.processID {
            sanitized["pid"] = Int(processID)
        }
        if let project = event.project {
            sanitized["project"] = project
        }
        return try? JSONSerialization.data(withJSONObject: sanitized, options: [.sortedKeys])
    }

    /// The helper adds a process-birth identifier itself rather than trusting
    /// lifecycle JSON supplied by another local process.
    public static func lifecycleStatePayloadData(
        from sanitizedPayload: Data,
        processStartIdentifier: UInt64
    ) -> Data? {
        guard processStartIdentifier > 0,
              processStartIdentifier <= UInt64(Int64.max),
              var object = try? JSONSerialization.jsonObject(with: sanitizedPayload) as? [String: Any] else {
            return nil
        }
        object["process_start_usec"] = Int64(processStartIdentifier)
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    public static func status(configText: String?) -> HookInstallStatus {
        guard let configText, !configText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .missingConfig
        }
        switch scanRootNotify(in: configText) {
        case .found(let range):
            return configText[range].contains(executableName) ? .installed : .otherNotify
        case .unsupported:
            return .otherNotify
        case .absent:
            return .notInstalled
        }
    }

    public static func applyingInstall(to configText: String?, hookPath: String) throws -> String {
        let assignment = "notify = [\"\(tomlEscape(hookPath))\"]"
        let block = "\(marker)\n\(assignment)\n"

        guard var text = configText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return block
        }

        switch scanRootNotify(in: text) {
        case .found(let range):
            let replacement = text[range].hasSuffix("\n") ? assignment + "\n" : assignment
            text.replaceSubrange(range, with: replacement)
            return text
        case .unsupported:
            throw HookEditError.unsupportedNotifySyntax
        case .absent(let insertionIndex):
            var insertion = block
            if insertionIndex > text.startIndex,
               text[text.index(before: insertionIndex)] != "\n" {
                insertion = "\n" + insertion
            }
            if insertionIndex < text.endIndex {
                insertion += "\n"
            }
            text.insert(contentsOf: insertion, at: insertionIndex)
            return text
        }
    }

    /// Builds a complete, side-effect-free edit plan from the config that exists
    /// at click time. Callers can validate this before writing the backup or config.
    public static func installPlan(
        for configText: String?,
        hookPath: String,
        replacingExisting: Bool
    ) throws -> HookInstallPlan {
        let liveStatus = status(configText: configText)
        if liveStatus == .otherNotify, !replacingExisting {
            throw HookEditError.replacementConfirmationRequired
        }

        let previousNotify: String?
        if liveStatus == .otherNotify, let configText {
            previousNotify = notifyAssignment(in: configText)
        } else {
            previousNotify = nil
        }

        let updated = try applyingInstall(to: configText, hookPath: hookPath)
        return HookInstallPlan(updatedConfig: updated, previousNotify: previousNotify)
    }

    /// Returns only the root-level notify assignment, including multiline arrays.
    /// Saving this narrow value avoids copying credentials or unrelated settings
    /// into CodexWave's backup file.
    public static func notifyAssignment(in configText: String) -> String? {
        guard case .found(let range) = scanRootNotify(in: configText) else { return nil }
        return String(configText[range]).trimmingCharacters(in: .newlines)
    }

    /// Replaces CodexWave's assignment in the current config with the previous
    /// assignment at the same location. All changes made elsewhere after install
    /// remain intact. A legacy full-config backup is accepted, but only its notify
    /// assignment is used.
    public static func restoringInstall(in configText: String, from backupText: String) -> String {
        guard let previous = notifyAssignment(in: backupText),
              !previous.contains(executableName),
              case .found(let currentRange) = scanRootNotify(in: configText),
              configText[currentRange].contains(executableName) else {
            return removingInstall(from: configText)
        }

        var text = configText
        let replacement = text[currentRange].hasSuffix("\n") ? previous + "\n" : previous
        text.replaceSubrange(currentRange, with: replacement)
        return removingMarker(from: text)
    }

    public static func removingInstall(from configText: String) -> String {
        var text = configText
        guard case .found(let range) = scanRootNotify(in: text),
              text[range].contains(executableName) else {
            return text
        }
        text.removeSubrange(range)

        text = removingMarker(from: text)

        while text.contains("\n\n\n") {
            text = text.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return text
    }

    private static func removingMarker(from configText: String) -> String {
        var text = configText
        if let markerRange = text.range(of: marker + "\n") {
            text.removeSubrange(markerRange)
        } else if let markerRange = text.range(of: marker) {
            text.removeSubrange(markerRange)
        }
        return text
    }

    public static func tomlEscape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private enum NotifyScan {
        case absent(insertionIndex: String.Index)
        case found(Range<String.Index>)
        case unsupported
    }

    /// Finds only a root-level `notify` key. If no root key exists, the returned
    /// insertion point is before the first TOML table so a new root key cannot
    /// accidentally become part of that table.
    private static func scanRootNotify(in text: String) -> NotifyScan {
        var cursor = text.startIndex
        var rootValueScan = BracketScan()

        while cursor < text.endIndex {
            let lineEnd = text[cursor...].firstIndex(of: "\n") ?? text.endIndex
            let line = text[cursor..<lineEnd]
            let trimmed = line.drop { $0 == " " || $0 == "\t" }
            let isAtRootBoundary = rootValueScan.balance == 0

            if isAtRootBoundary, trimmed.first == "[" {
                return .absent(insertionIndex: cursor)
            }

            if isAtRootBoundary,
               trimmed.range(of: #"^[\"']notify[\"'][ \t]*="#,
                             options: .regularExpression) != nil {
                return .unsupported
            }

            if isAtRootBoundary,
               line.range(of: #"^[ \t]*notify[ \t]*="#,
                          options: .regularExpression) != nil {
                var end = lineEnd
                var scan = BracketScan()
                guard scan.consume(line) else { return .unsupported }

                while scan.sawArray, scan.balance > 0, end < text.endIndex {
                    let nextStart = text.index(after: end)
                    let nextEnd = text[nextStart...].firstIndex(of: "\n") ?? text.endIndex
                    guard scan.consume(text[nextStart..<nextEnd]) else { return .unsupported }
                    end = nextEnd
                }
                guard !scan.sawArray || scan.balance == 0 else { return .unsupported }
                if end < text.endIndex {
                    end = text.index(after: end)
                }
                return .found(cursor..<end)
            }

            guard rootValueScan.consume(line) else { return .unsupported }

            guard lineEnd < text.endIndex else { break }
            cursor = text.index(after: lineEnd)
        }
        guard rootValueScan.balance == 0 else { return .unsupported }
        return .absent(insertionIndex: text.endIndex)
    }

    private struct BracketScan {
        var balance = 0
        var sawArray = false

        mutating func consume(_ line: Substring) -> Bool {
            var quote: Character?
            var escaped = false

            for character in line {
                if let activeQuote = quote {
                    if activeQuote == "\"", escaped {
                        escaped = false
                    } else if activeQuote == "\"", character == "\\" {
                        escaped = true
                    } else if character == activeQuote {
                        quote = nil
                    }
                    continue
                }

                if character == "#" { break }
                if character == "\"" || character == "'" {
                    quote = character
                } else if character == "[" {
                    sawArray = true
                    balance += 1
                } else if character == "]" {
                    balance -= 1
                    if balance < 0 { return false }
                }
            }

            // Basic and literal strings cannot cross a physical line. Refuse
            // triple-quoted/otherwise unusual syntax instead of guessing a range.
            return quote == nil
        }
    }
}
