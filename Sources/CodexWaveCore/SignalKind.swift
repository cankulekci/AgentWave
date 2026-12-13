import Foundation

public enum SignalKind: String, Codable, CaseIterable, Sendable {
    case success
    case ended
    case failure
    case approval
    case skipped
    case running
    case cancelled
    case input

    public var title: String {
        switch self {
        case .success: return "Completed"
        case .ended: return "Ended"
        case .failure: return "Failed"
        case .approval: return "Needs approval"
        case .skipped: return "Skipped"
        case .running: return "Running"
        case .cancelled: return "Cancelled"
        case .input: return "Needs input"
        }
    }

    /// Approval and input requests interrupt the queue and never group.
    public var isAttention: Bool { self == .approval || self == .input }

    /// Kinds that own a signal profile. `ended` reuses the completion profile.
    public static var profiled: [SignalKind] { [.success, .failure, .cancelled, .approval, .input] }

    /// Haptic tick spacing. Completion uses quick ticks; approval uses slower taps.
    public var hapticInterval: TimeInterval {
        switch self {
        case .success, .ended: return 0.07
        case .failure, .cancelled: return 0.12
        case .approval, .input: return 0.22
        case .skipped, .running: return 0.07
        }
    }

    public var hapticDurationFactor: Double {
        switch self {
        case .success, .ended: return 1.0
        case .failure: return 0.55
        case .cancelled: return 0.4
        case .approval: return 0.8
        case .input: return 0.5
        case .skipped, .running: return 0
        }
    }
}

public enum SignalSource: String, Codable, Sendable {
    case process
    case notify
    case host
    case test
}

public struct CompletionRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var kind: SignalKind
    public var source: SignalSource
    public var detail: String
    public var deliveryNote: String?
    public var integration: String?
    public var hostIntegration: String?

    public init(
        id: UUID = UUID(),
        date: Date = Date(),
        kind: SignalKind,
        source: SignalSource,
        detail: String,
        deliveryNote: String? = nil,
        integration: String? = nil,
        hostIntegration: String? = nil
    ) {
        self.id = id
        self.date = date
        self.kind = kind
        self.source = source
        self.detail = detail
        self.deliveryNote = deliveryNote
        self.integration = integration
        self.hostIntegration = hostIntegration
    }
}

public enum CompletionHistory {
    public static let limit = 3
    public static let persistenceSchemaVersion = 2
    /// Schema versions whose labels were already metadata-only.
    public static let safeLabelSchemaVersions: Set<Int> = [1, 2]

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
        guard record.source == .notify || record.source == .host else { return record }

        let detail = record.detail
        let containsControlCharacter = detail.unicodeScalars.contains {
            CharacterSet.controlCharacters.contains($0)
        }
        let isCurrentSafeLabel = schemaVersion.map(safeLabelSchemaVersions.contains) == true
            && detail.count <= 100
            && !containsControlCharacter
            && isMetadataLabel(detail)
        guard !isCurrentSafeLabel else { return record }

        var sanitized = record
        sanitized.detail = "Agent notification"
        return sanitized
    }

    /// "Agent notification", "Agent · project", or "Host · Engine · project".
    static func isMetadataLabel(_ detail: String) -> Bool {
        let names = IntegrationID.allCases.map(\.displayName)
        if names.contains(where: { detail == "\($0) notification" }) { return true }
        let parts = detail.components(separatedBy: " · ")
        guard parts.count >= 2, names.contains(parts[0]) else { return false }
        if parts.count == 2 { return true }
        return parts.count == 3 && names.contains(parts[1])
    }
}
