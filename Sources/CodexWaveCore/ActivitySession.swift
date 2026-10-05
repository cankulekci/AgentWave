import Foundation

public struct ActivitySession: Identifiable, Equatable, Sendable {
    public var id: String
    public var agent: WatchedAgent
    public var processID: Int32
    public var processStartIdentifier: UInt64
    public var project: String?
    public var startedAt: Date
    public var updatedAt: Date
    public var kind: SignalKind
    public var source: SignalSource
    public var ownerBundleID: String?
    public var approvalSince: Date?
    public var reminderAcknowledged = false

    public init(agent: WatchedAgent, processID: Int32, birth: UInt64, project: String?,
                startedAt: Date = Date(), kind: SignalKind = .running,
                source: SignalSource, ownerBundleID: String? = nil) {
        self.id = Self.key(agent: agent, pid: processID, birth: birth)
        self.agent = agent
        self.processID = processID
        self.processStartIdentifier = birth
        self.project = project
        self.startedAt = startedAt
        self.updatedAt = startedAt
        self.kind = kind
        self.source = source
        self.ownerBundleID = ownerBundleID
        self.approvalSince = kind == .approval ? startedAt : nil
    }

    public static func key(agent: WatchedAgent, pid: Int32, birth: UInt64) -> String {
        "\(agent.rawValue)-\(pid)-\(birth)"
    }

    public var title: String { project.map { "\(agent.displayName) · \($0)" } ?? agent.displayName }

    public func elapsed(at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(startedAt)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    public mutating func receive(kind: SignalKind, at date: Date) {
        guard date >= updatedAt else { return }
        if kind == .approval, self.kind != .approval {
            approvalSince = date
            reminderAcknowledged = false
        } else if kind != .approval {
            approvalSince = nil
            reminderAcknowledged = false
        }
        self.kind = kind
        updatedAt = date
    }

    public func reminderIsDue(at now: Date, interval: TimeInterval) -> Bool {
        kind == .approval && !reminderAcknowledged
            && approvalSince.map { now.timeIntervalSince($0) >= interval } == true
    }
}

public struct ProcessSessionSnapshot: Equatable, Sendable {
    public var session: ActivitySession
    public var ancestors: [Int32]
    /// False when the process has no controlling terminal. See `ProcessOriginPolicy`.
    public var hasControllingTerminal: Bool
    public init(session: ActivitySession, ancestors: [Int32], hasControllingTerminal: Bool = true) {
        self.session = session
        self.ancestors = ancestors
        self.hasControllingTerminal = hasControllingTerminal
    }
}

public enum SessionProcessPolicy {
    /// A launcher and its child represent one invocation; siblings remain separate.
    public static func roots(_ snapshots: [ProcessSessionSnapshot]) -> [ProcessSessionSnapshot] {
        snapshots.filter { child in
            !snapshots.contains { parent in
                parent.session.agent == child.session.agent
                    && child.ancestors.contains(parent.session.processID)
            }
        }
    }
}
