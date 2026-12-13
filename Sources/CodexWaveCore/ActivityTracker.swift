import Foundation

/// Owns the live session table. Mailbox events, host adapters, and process
/// scans all arrive here; outcomes are emitted exactly once per result.
@MainActor
public final class ActivityTracker {
    public private(set) var sessions: [String: ActivitySession] = [:]
    /// Hook- and host-managed sessions, by id. They hide process rows for the same process.
    private var covered: [String: ActivitySession] = [:]
    private var delivered: [String: Date] = [:]
    private var generations: [String: Int] = [:]
    private var recentlyEnded: [String: Date] = [:]
    private var previousSnapshot: [ProcessSessionSnapshot] = []
    public var onChange: (([ActivitySession]) -> Void)?
    public var onOutcome: ((ActivitySession, SignalKind) -> Void)?

    /// How long a row may stay in `unknown` before it is dropped silently.
    public static let unknownRetention: TimeInterval = 600
    private static let ledgerRetention: TimeInterval = 300

    private let directory: URL
    public init(directory: URL = CodexNotifyHook.applicationSupportDirectory) { self.directory = directory }

    public func reset() {
        sessions = [:]
        covered = [:]
        delivered = [:]
        generations = [:]
        recentlyEnded = [:]
        previousSnapshot = []
        publish()
    }

    public func disable(_ integration: IntegrationID) {
        sessions = sessions.filter { $0.value.governingIntegration != integration }
        covered = covered.filter { $0.value.governingIntegration != integration }
        previousSnapshot.removeAll { $0.session.governingIntegration == integration }
        publish()
    }

    public func disable(_ agent: WatchedAgent) { disable(agent.integration) }

    public func acknowledge(_ id: String) {
        sessions[id]?.reminderAcknowledged = true
        publish()
    }

    // MARK: Lifecycle events

    public func receive(_ event: CodexNotifyEvent) {
        let now = event.occurredAt ?? Date()
        guard let base = event.sessionKey else {
            // Legacy Codex completion can lack an identity. Never invent an active session.
            let session = ActivitySession(key: SessionKey(integration: event.integration, instance: "", session: ""),
                                          project: event.project, startedAt: now, state: event.state, source: event.source)
            if event.state.isTerminal, !event.replayed { onOutcome?(session, event.kind) }
            return
        }
        let existing = sessions.values.first { $0.key.baseKey == base.baseKey }
        var key = base
        if let existing {
            key.generation = existing.key.generation
        } else if event.state.isActive {
            key.generation = (generations[base.baseKey] ?? 0) + 1
            generations[base.baseKey] = key.generation
        } else {
            key.generation = generations[base.baseKey] ?? 0
        }
        // A result for an earlier turn must not touch the turn that replaced it.
        if let existing, event.state.isTerminal, let turn = event.turn, let current = existing.turn, turn != current { return }

        // New rows start idle so the first event is a real transition.
        var session = existing ?? ActivitySession(
            key: key, engine: event.engine, hostIntegration: event.hostIntegration,
            processID: event.processID, birth: event.processStartIdentifier, project: event.project,
            startedAt: event.startedAt ?? now, state: .idle, source: event.source, ownerBundleID: event.ownerBundleID)
        session.project = event.project ?? session.project
        session.ownerBundleID = event.ownerBundleID ?? session.ownerBundleID
        session.engine = event.engine ?? session.engine
        session.hostIntegration = event.hostIntegration ?? session.hostIntegration
        session.parent = event.parent ?? session.parent
        if let pid = event.processID { session.processID = pid; session.processStartIdentifier = event.processStartIdentifier }
        session.source = event.source

        if event.state.isActive {
            if event.source == .notify { guard markerIsCurrent(event) else { return } }
            guard now >= session.updatedAt else { return }
            let wasApproval = session.state == .waitingApproval
            let wasInput = session.state == .waitingInput
            let previousRequests = session.pendingRequests
            session.receive(state: event.state, at: now, requestID: event.requestID, turn: event.turn, sequence: event.sequence)
            if existing == nil { session.startedAt = event.startedAt ?? now }
            store(session)
            publish()
            guard !event.replayed else { return }
            if session.state == .waitingApproval {
                let newRequest = event.requestID.map { !previousRequests.contains($0) } ?? !wasApproval
                if !wasApproval || newRequest { onOutcome?(session, .approval) }
            } else if session.state == .waitingInput, !wasInput {
                onOutcome?(session, .input)
            }
        } else if event.state == .unknown {
            guard existing != nil, now >= session.updatedAt else { return }
            session.receive(state: .unknown, at: now)
            store(session)
            publish()
        } else {
            if let existing, now < existing.updatedAt { return }
            sessions.removeValue(forKey: session.id)
            recentlyEnded[base.baseKey] = Date()
            let deliveryID = "\(key.key)|\(event.turn ?? String(now.timeIntervalSince1970))|\(event.kind.rawValue)"
            if !event.replayed, delivered[deliveryID] == nil {
                delivered[deliveryID] = Date()
                session.receive(state: event.state, at: now, turn: event.turn)
                if session.parent == nil { onOutcome?(session, event.kind) }
            }
            // A managed run remains excluded from process fallback through its process exit.
            if event.source != .process { covered[session.id] = session }
            removeCoveredProcessRows()
            publish()
        }
    }

    /// Full state of one integration after a host adapter (re)connects. Rows
    /// that are missing from the snapshot and were already `unknown` disappear
    /// silently; everything else is applied as ordinary events.
    public func applySnapshot(integration: IntegrationID, events: [CodexNotifyEvent]) {
        let present = Set(events.compactMap { $0.sessionKey?.baseKey })
        for session in sessions.values where session.integration == integration && session.source == .host
            && session.state == .unknown && !present.contains(session.key.baseKey) {
            sessions.removeValue(forKey: session.id)
        }
        for event in events { receive(event) }
        publish()
    }

    /// Connection to a host was lost. Active rows become `unknown`; no result is claimed.
    public func markConnectionLost(integration: IntegrationID) {
        let now = Date()
        for (id, var session) in sessions where session.integration == integration && session.source == .host && session.state.isActive {
            session.receive(state: .unknown, at: now)
            sessions[id] = session
        }
        publish()
    }

    // MARK: Process scans

    public func apply(_ snapshots: [ProcessSessionSnapshot]) {
        previousSnapshot = snapshots
        let eligible = snapshots.filter { !isCovered($0) }
        let ids = Set(eligible.map { $0.session.id })
        let ended = sessions.values.filter { $0.source == .process && !ids.contains($0.id) }
        for old in ended {
            sessions.removeValue(forKey: old.id)
            if !covered.values.contains(where: { $0.processID == old.processID && $0.processStartIdentifier == old.processStartIdentifier }) {
                onOutcome?(old, .ended)
            }
        }
        for snapshot in eligible where sessions[snapshot.session.id] == nil {
            sessions[snapshot.session.id] = snapshot.session
        }
        publish()
        // Prune after applying this snapshot, so a final process exit cannot duplicate a hook result.
        covered = covered.filter { entry in
            guard let pid = entry.value.processID else { return entry.value.source == .host }
            return ProcessIdentity.startIdentifier(processID: pid) == entry.value.processStartIdentifier
        }
        let cutoff = Date().addingTimeInterval(-Self.ledgerRetention)
        delivered = delivered.filter { $0.value > cutoff }
        recentlyEnded = recentlyEnded.filter { $0.value > cutoff }
    }

    /// Drops mailbox sessions whose process or marker is gone, and rows left in
    /// `unknown` for too long.
    public func prune() {
        let now = Date()
        sessions = sessions.filter { _, session in
            if session.state == .unknown { return now.timeIntervalSince(session.updatedAt) < Self.unknownRetention }
            guard session.source == .notify else { return true }
            guard let pid = session.processID,
                  ProcessIdentity.startIdentifier(processID: pid) == session.processStartIdentifier,
                  let marker = MarkerStore.read(MarkerStore.url(for: session.key, directory: directory)),
                  marker.processStartIdentifier == session.processStartIdentifier else { return false }
            return marker.state.isActive
        }
        publish()
    }

    private func markerIsCurrent(_ event: CodexNotifyEvent) -> Bool {
        guard let pid = event.processID,
              ProcessIdentity.startIdentifier(processID: pid) == event.processStartIdentifier,
              let key = event.sessionKey,
              let marker = MarkerStore.read(MarkerStore.url(for: key, directory: directory)),
              marker.processStartIdentifier == event.processStartIdentifier,
              marker.session == event.session else { return false }
        if let sequence = event.sequence { return marker.sequence == sequence }
        return marker.state == event.state && (event.occurredAt == nil || marker.occurredAt == event.occurredAt)
    }

    private func store(_ session: ActivitySession) {
        sessions[session.id] = session
        if session.source != .process { covered[session.id] = session }
        removeCoveredProcessRows()
    }

    private func isCovered(_ snapshot: ProcessSessionSnapshot) -> Bool {
        guard let pid = snapshot.session.processID else { return false }
        return covered.values.contains { known in
            guard let knownPID = known.processID else { return false }
            let sameProcess = knownPID == pid && known.processStartIdentifier == snapshot.session.processStartIdentifier
            guard ProcessIdentity.startIdentifier(processID: knownPID) == known.processStartIdentifier || sameProcess else { return false }
            return sameProcess
                || snapshot.ancestors.contains(knownPID)
                || (known.integration == snapshot.session.integration && ProcessIdentity.ancestors(processID: knownPID).contains(pid))
        }
    }

    private func removeCoveredProcessRows() {
        for snapshot in previousSnapshot where isCovered(snapshot) {
            if sessions[snapshot.session.id]?.source == .process { sessions.removeValue(forKey: snapshot.session.id) }
        }
    }

    private func publish() {
        // Parents show how many sub-agents are running beneath them.
        let children = sessions.values.reduce(into: [String: Int]()) { counts, session in
            if let parent = session.parent {
                let key = SessionKey(integration: session.integration, instance: session.key.instance, session: parent)
                counts[key.baseKey, default: 0] += 1
            }
        }
        for (id, var session) in sessions where session.childCount != (children[session.key.baseKey] ?? 0) {
            session.childCount = children[session.key.baseKey] ?? 0
            sessions[id] = session
        }
        onChange?(sessions.values.sorted {
            let left = $0.kind.isAttention, right = $1.kind.isAttention
            if left != right { return left }
            return $0.startedAt == $1.startedAt ? $0.id < $1.id : $0.startedAt < $1.startedAt
        })
    }
}
