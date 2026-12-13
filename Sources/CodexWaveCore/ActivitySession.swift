import Foundation

public struct ActivitySession: Identifiable, Equatable, Sendable {
    public var key: SessionKey
    public var id: String { key.key }
    /// The agent doing the work when a host owns the row.
    public var engine: IntegrationID?
    /// Host attributed from the owning application or daemon, even when no host adapter is connected.
    public var hostIntegration: IntegrationID?
    public var processID: Int32?
    public var processStartIdentifier: UInt64?
    /// Hashed parent session for sub-agents.
    public var parent: String?
    /// Hashed turn identifier of the most recent event.
    public var turn: String?
    public var state: SessionState
    /// Hashed identifiers of approvals still waiting. Resolving one removes only that one.
    public var pendingRequests: Set<String> = []
    public var lastSequence: UInt64?
    public var childCount = 0
    public var project: String?
    public var startedAt: Date
    public var updatedAt: Date
    public var source: SignalSource
    public var ownerBundleID: String?
    public var approvalSince: Date?
    public var reminderAcknowledged = false

    public init(key: SessionKey, engine: IntegrationID? = nil, hostIntegration: IntegrationID? = nil,
                processID: Int32? = nil, birth: UInt64? = nil, project: String?,
                startedAt: Date = Date(), state: SessionState = .running,
                source: SignalSource, ownerBundleID: String? = nil) {
        self.key = key
        self.engine = engine
        self.hostIntegration = hostIntegration
        self.processID = processID
        self.processStartIdentifier = birth
        self.project = project
        self.startedAt = startedAt
        self.updatedAt = startedAt
        self.state = state
        self.source = source
        self.ownerBundleID = ownerBundleID
        self.approvalSince = state == .waitingApproval ? startedAt : nil
    }

    /// Process-scan and legacy convenience initializer.
    public init(agent: WatchedAgent, processID: Int32, birth: UInt64, project: String?,
                startedAt: Date = Date(), kind: SignalKind = .running,
                source: SignalSource, ownerBundleID: String? = nil) {
        self.init(key: .process(agent, pid: processID, birth: birth), processID: processID, birth: birth,
                  project: project, startedAt: startedAt, state: SessionState(legacyKind: kind),
                  source: source, ownerBundleID: ownerBundleID)
    }

    public static func key(agent: WatchedAgent, pid: Int32, birth: UInt64) -> String {
        SessionKey.process(agent, pid: pid, birth: birth).key
    }

    public var integration: IntegrationID { key.integration }
    /// The toggle and profile that govern this row.
    public var governingIntegration: IntegrationID { hostIntegration ?? key.integration }
    /// Feedback vocabulary for the current state.
    public var kind: SignalKind { state.signalKind ?? .skipped }

    public var title: String {
        var names = [governingIntegration.displayName]
        if let engine, engine != governingIntegration { names.append(engine.displayName) }
        if let project { names.append(project) }
        return names.joined(separator: " · ")
    }

    public func elapsed(at now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(startedAt)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    public mutating func receive(kind: SignalKind, at date: Date) {
        receive(state: SessionState(legacyKind: kind), at: date)
    }

    /// Applies a newer event. Older events are ignored. Returns false when nothing changed.
    @discardableResult
    public mutating func receive(state next: SessionState, at date: Date, requestID: String? = nil,
                                 turn: String? = nil, sequence: UInt64? = nil) -> Bool {
        guard date >= updatedAt else { return false }
        if let turn { self.turn = turn }
        if let sequence { lastSequence = sequence }
        switch next {
        case .waitingApproval:
            if let requestID { pendingRequests.insert(requestID) }
            if state != .waitingApproval {
                approvalSince = date
                reminderAcknowledged = false
            }
            state = .waitingApproval
        case .running, .finishing, .waitingInput:
            if let requestID {
                pendingRequests.remove(requestID)
                if !pendingRequests.isEmpty {
                    updatedAt = date
                    return true
                }
            } else {
                pendingRequests = []
            }
            approvalSince = nil
            reminderAcknowledged = false
            state = next
        default:
            approvalSince = nil
            reminderAcknowledged = false
            pendingRequests = []
            state = next
        }
        updatedAt = date
        return true
    }

    public func reminderIsDue(at now: Date, interval: TimeInterval) -> Bool {
        state == .waitingApproval && !reminderAcknowledged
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
                parent.session.integration == child.session.integration
                    && parent.session.processID.map { child.ancestors.contains($0) } == true
            }
        }
    }
}
