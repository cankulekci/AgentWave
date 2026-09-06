import Foundation

public enum SignalKind: String, Codable, CaseIterable, Sendable {
    case success
    case ended
    case failure
    case approval
    case skipped
    case running

    public var title: String {
        switch self {
        case .success: return "Completed"
        case .ended: return "Ended"
        case .failure: return "Failed"
        case .approval: return "Needs approval"
        case .skipped: return "Skipped"
        case .running: return "Running"
        }
    }

    /// Haptic tick spacing. Completion uses quick ticks; approval uses slower taps.
    public var hapticInterval: TimeInterval {
        switch self {
        case .success, .ended: return 0.07
        case .failure: return 0.12
        case .approval: return 0.22
        case .skipped, .running: return 0.07
        }
    }

    public var hapticDurationFactor: Double {
        switch self {
        case .success, .ended: return 1.0
        case .failure: return 0.55
        case .approval: return 0.8
        case .skipped, .running: return 0
        }
    }
}

public enum SignalSource: String, Codable, Sendable {
    case process
    case notify
    case test
}

public struct CompletionRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var kind: SignalKind
    public var source: SignalSource
    public var detail: String
    public var deliveryNote: String?

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        kind: SignalKind,
        source: SignalSource,
        detail: String,
        deliveryNote: String? = nil
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.source = source
        self.detail = detail
        self.deliveryNote = deliveryNote
    }
}

public enum CompletionHistory {
    public static let limit = 3
    public static let persistenceSchemaVersion = 1

    public static func appending(_ record: CompletionRecord, to existing: [CompletionRecord]) -> [CompletionRecord] {
        Array(([record] + existing).prefix(limit))
    }

    /// Older builds could persist arbitrary assistant text. Records without the
    /// current schema marker are therefore scrubbed unconditionally; only
    /// current, metadata-only agent labels are eligible to survive.
    public static func sanitizingPersistedNotification(
        _ record: CompletionRecord,
        schemaVersion: Int?
    ) -> CompletionRecord {
        guard record.source == .notify else { return record }

        let detail = record.detail
        let containsControlCharacter = detail.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0)
        }
        let isCurrentSafeLabel = schemaVersion == persistenceSchemaVersion
            && detail.count <= 100
            && !containsControlCharacter
            && WatchedAgent.allCases.contains { agent in
                detail == "\(agent.displayName) notification"
                    || detail.hasPrefix("\(agent.displayName) · ")
            }
        guard !isCurrentSafeLabel else { return record }

        var sanitized = record
        sanitized.detail = "Agent notification"
        return sanitized
    }
}

public enum CompletionDebounce {
    public static let window: TimeInterval = 2.5

    /// Process-exit fires after a notify turn-complete in the same REPL — ignore the duplicate.
    public static func shouldIgnoreProcessExit(lastNotify: Date?, now: Date = Date()) -> Bool {
        guard let lastNotify else { return false }
        return now.timeIntervalSince(lastNotify) < window
    }
}
