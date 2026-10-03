import Foundation

@MainActor
public final class ActivityTracker {
    public private(set) var sessions: [String: ActivitySession] = [:]
    private var covered: [String: ActivitySession] = [:]
    private var delivered: [String: Date] = [:]
    private var previousSnapshot: [ProcessSessionSnapshot] = []
    public var onChange: (([ActivitySession]) -> Void)?
    public var onOutcome: ((ActivitySession, SignalKind) -> Void)?

    private let directory: URL
    public init(directory: URL = CodexNotifyHook.applicationSupportDirectory) { self.directory = directory }

    public func reset() {
        sessions = [:]
        covered = [:]
        delivered = [:]
        previousSnapshot = []
        publish()
    }

    public func disable(_ agent: WatchedAgent) {
        sessions = sessions.filter { $0.value.agent != agent }
        covered = covered.filter { $0.value.agent != agent }
        previousSnapshot.removeAll { $0.session.agent == agent }
        publish()
    }

    public func acknowledge(_ id: String) {
        sessions[id]?.reminderAcknowledged = true
        publish()
    }

    public func receive(_ event: CodexNotifyEvent) {
        let now = event.occurredAt ?? Date()
        guard let pid = event.processID, let birth = event.processStartIdentifier else {
            // Legacy Codex completion can lack an identity. Never invent an active session.
            let session = ActivitySession(agent: event.agent, processID: 0, birth: 0,
                                          project: event.project, startedAt: now, kind: event.kind, source: .notify)
            if event.kind != .running { onOutcome?(session, event.kind) }
            return
        }
        let id = ActivitySession.key(agent: event.agent, pid: pid, birth: birth)
        var session = sessions[id].flatMap { $0.source == .notify ? $0 : nil } ?? ActivitySession(agent: event.agent, processID: pid, birth: birth,
            project: event.project, startedAt: event.startedAt ?? now, source: .notify, ownerBundleID: event.ownerBundleID)
        session.project = event.project ?? session.project
        session.ownerBundleID = event.ownerBundleID ?? session.ownerBundleID
        session.source = .notify
        // A managed run remains excluded from process fallback through its process exit.
        covered[id] = session
        if event.kind == .running || event.kind == .approval {
            guard markerIsCurrent(event), now >= session.updatedAt else { return }
            let wasWaiting = sessions[id]?.kind == .approval
            session.receive(kind: event.kind, at: now)
            sessions[id] = session
            removeCoveredProcessRows()
            publish()
            if event.kind == .approval, !wasWaiting { onOutcome?(session, .approval) }
        } else {
            if sessions[id].map({ now >= $0.updatedAt }) ?? true { sessions.removeValue(forKey: id) }
            let deliveryID = "\(id)-\(now.timeIntervalSince1970)-\(event.kind.rawValue)"
            if delivered[deliveryID] == nil {
                delivered[deliveryID] = Date()
                session.receive(kind: event.kind, at: now)
                onOutcome?(session, event.kind)
            }
            removeCoveredProcessRows()
            publish()
        }
    }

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
        covered = covered.filter { ProcessIdentity.startIdentifier(processID: $0.value.processID) == $0.value.processStartIdentifier }
        delivered = delivered.filter { Date().timeIntervalSince($0.value) < 300 }
    }

    public func prune() {
        sessions = sessions.filter { _, session in
            guard session.source == .notify else { return true }
            guard ProcessIdentity.startIdentifier(processID: session.processID) == session.processStartIdentifier,
                  let url = CodexNotifyHook.activeStateURL(agent: session.agent, processID: session.processID),
                  let json = try? EventMailbox.readText(directory.appendingPathComponent(url.lastPathComponent)),
                  let marker = CodexNotifyEvent.parse(json: json),
                  marker.processStartIdentifier == session.processStartIdentifier else { return false }
            return marker.kind == .running || marker.kind == .approval
        }
        publish()
    }

    private func markerIsCurrent(_ event: CodexNotifyEvent) -> Bool {
        guard let pid = event.processID,
              ProcessIdentity.startIdentifier(processID: pid) == event.processStartIdentifier,
              let url = CodexNotifyHook.activeStateURL(agent: event.agent, processID: pid),
              let json = try? EventMailbox.readText(directory.appendingPathComponent(url.lastPathComponent)), let marker = CodexNotifyEvent.parse(json: json),
              marker.processStartIdentifier == event.processStartIdentifier,
              marker.kind == event.kind else { return false }
        return event.occurredAt == nil || marker.occurredAt == event.occurredAt
    }

    private func isCovered(_ snapshot: ProcessSessionSnapshot) -> Bool {
        covered.values.contains { known in
            guard ProcessIdentity.startIdentifier(processID: known.processID) == known.processStartIdentifier
                || (known.processID == snapshot.session.processID && known.processStartIdentifier == snapshot.session.processStartIdentifier) else { return false }
            return (known.processID == snapshot.session.processID && known.processStartIdentifier == snapshot.session.processStartIdentifier)
                || snapshot.ancestors.contains(known.processID)
                || (known.agent == snapshot.session.agent && ProcessIdentity.ancestors(processID: known.processID).contains(snapshot.session.processID))
        }
    }

    private func removeCoveredProcessRows() {
        for snapshot in previousSnapshot where isCovered(snapshot) {
            if sessions[snapshot.session.id]?.source == .process { sessions.removeValue(forKey: snapshot.session.id) }
        }
    }

    private func publish() {
        onChange?(sessions.values.sorted {
            if ($0.kind == .approval) != ($1.kind == .approval) { return $0.kind == .approval }
            return $0.startedAt == $1.startedAt ? $0.id < $1.id : $0.startedAt < $1.startedAt
        })
    }
}
