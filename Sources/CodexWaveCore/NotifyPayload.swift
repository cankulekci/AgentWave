import Foundation

/// One normalized lifecycle event. Mailbox files (schema 1 and 2), host
/// adapters, and process scans all produce this type; the tracker consumes it.
public struct CodexNotifyEvent: Equatable, Sendable {
    public var type: String
    public var schema: Int
    public var integration: IntegrationID
    public var engine: IntegrationID?
    public var hostIntegration: IntegrationID?
    public var instance: String?
    public var session: String?
    public var engineSession: String?
    public var turn: String?
    public var parent: String?
    public var requestID: String?
    public var sequence: UInt64?
    public var state: SessionState
    public var processID: Int32?
    public var processStartIdentifier: UInt64?
    public var project: String?
    public var summary: String
    public var occurredAt: Date?
    public var startedAt: Date?
    public var ownerBundleID: String?
    public var source: SignalSource = .notify
    public var replayed = false

    public init(
        type: String,
        schema: Int = 1,
        integration: IntegrationID = .codex,
        engine: IntegrationID? = nil,
        hostIntegration: IntegrationID? = nil,
        instance: String? = nil,
        session: String? = nil,
        engineSession: String? = nil,
        turn: String? = nil,
        parent: String? = nil,
        requestID: String? = nil,
        sequence: UInt64? = nil,
        state: SessionState,
        processID: Int32? = nil,
        processStartIdentifier: UInt64? = nil,
        project: String?,
        summary: String? = nil,
        occurredAt: Date? = nil,
        startedAt: Date? = nil,
        ownerBundleID: String? = nil
    ) {
        self.type = type
        self.schema = schema
        self.integration = integration
        self.engine = engine
        self.hostIntegration = hostIntegration
        self.instance = instance
        self.session = session
        self.engineSession = engineSession
        self.turn = turn
        self.parent = parent
        self.requestID = requestID
        self.sequence = sequence
        self.state = state
        self.processID = processID
        self.processStartIdentifier = processStartIdentifier
        self.project = project
        self.summary = summary ?? Self.summary(integration: integration, engine: engine, host: hostIntegration, project: project)
        self.occurredAt = occurredAt
        self.startedAt = startedAt
        self.ownerBundleID = ownerBundleID
    }

    /// Legacy initializer kept for the schema-1 vocabulary.
    public init(type: String, agent: WatchedAgent = .codex, processID: Int32? = nil,
                processStartIdentifier: UInt64? = nil, project: String?, kind: SignalKind,
                summary: String, occurredAt: Date? = nil, startedAt: Date? = nil, ownerBundleID: String? = nil) {
        self.init(type: type, schema: 1, integration: agent.integration, state: SessionState(legacyKind: kind),
                  processID: processID, processStartIdentifier: processStartIdentifier, project: project,
                  summary: summary, occurredAt: occurredAt, startedAt: startedAt, ownerBundleID: ownerBundleID)
    }

    public var agent: WatchedAgent? { integration.watchedAgent }
    public var kind: SignalKind { state.signalKind ?? .skipped }

    /// Lifecycle events carry a process identity and maintain a marker file.
    public var isLifecycleSignal: Bool {
        if schema >= 2 { return processID != nil }
        return (agent?.usesLifecycleSignals ?? false) && type.lowercased().hasPrefix("codexwave-")
    }

    /// Identity of the conversation when the event carries one.
    public var sessionKey: SessionKey? {
        if let instance, let session {
            return SessionKey(integration: integration, instance: instance, session: session)
        }
        guard let processID, let birth = processStartIdentifier else { return nil }
        let identity = SessionKey.processIdentityString(pid: processID, birth: birth)
        return SessionKey(integration: integration, instance: identity, session: identity)
    }

    public static func summary(integration: IntegrationID, engine: IntegrationID?, host: IntegrationID?, project: String?) -> String {
        let governing = host ?? integration
        var names = [governing.displayName]
        if let engine, engine != governing { names.append(engine.displayName) }
        if let project { names.append(project) }
        return names.count == 1 ? "\(governing.displayName) notification" : names.joined(separator: " · ")
    }

    public static func parse(json: String) -> CodexNotifyEvent? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return parse(object: object)
    }

    public static func parse(object: [String: Any]) -> CodexNotifyEvent? {
        if (object["schema"] as? NSNumber)?.intValue == 2 { return parseV2(object) }
        return parseV1(object)
    }

    // MARK: Schema 2

    public static let v2Keys: Set<String> = [
        "schema", "integration", "engine", "host", "instance", "session", "engine_session", "turn", "parent",
        "request_id", "state", "seq", "pid", "process_start_usec", "project", "owner_bundle_id", "occurred_at", "started_at"
    ]

    private static func parseV2(_ object: [String: Any]) -> CodexNotifyEvent? {
        guard let rawIntegration = object["integration"] as? String,
              let integration = IntegrationID(rawValue: rawIntegration.lowercased()),
              let rawState = object["state"] as? String,
              let state = SessionState(rawValue: rawState.lowercased()) else { return nil }
        let engine = (object["engine"] as? String).flatMap { IntegrationID(rawValue: $0.lowercased()) }
        let host = (object["host"] as? String).flatMap { IntegrationID(rawValue: $0.lowercased()) }
        let processID = parseProcessID(object["pid"])
        let rawProject = (object["project"] as? String) ?? (object["cwd"] as? String)
        let project = rawProject.flatMap(sanitizedProjectName)
        return CodexNotifyEvent(
            type: "state:\(state.rawValue)",
            schema: 2,
            integration: integration,
            engine: engine,
            hostIntegration: host,
            instance: hashedID(object["instance"]),
            session: hashedID(object["session"]),
            engineSession: hashedID(object["engine_session"]),
            turn: hashedID(object["turn"]),
            parent: hashedID(object["parent"]),
            requestID: hashedID(object["request_id"]),
            sequence: parsePositiveUInt64(object["seq"]),
            state: state,
            processID: processID,
            processStartIdentifier: parsePositiveUInt64(object["process_start_usec"]),
            project: project,
            occurredAt: date(object["occurred_at"]),
            startedAt: date(object["started_at"]),
            ownerBundleID: (object["owner_bundle_id"] as? String).flatMap(sanitizedBundleID)
        )
    }

    private static func hashedID(_ value: Any?) -> String? {
        guard let text = value as? String, IdentityHash.isHashed(text) else { return nil }
        return text
    }

    // MARK: Schema 1

    private static func parseV1(_ object: [String: Any]) -> CodexNotifyEvent? {
        let type = (object["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !type.isEmpty, type.utf8.count <= 128 else { return nil }

        guard let kind = SignalKind.fromNotifyType(type) else { return nil }

        let agent: WatchedAgent
        if let rawAgent = object["agent"] as? String {
            guard let parsed = WatchedAgent(rawValue: rawAgent.lowercased()) else { return nil }
            agent = parsed
        } else {
            agent = .codex
        }

        let processID = parseProcessID(object["pid"])
        if agent.usesLifecycleSignals, processID == nil {
            return nil
        }
        let processStartIdentifier = parsePositiveUInt64(object["process_start_usec"])

        let rawProject = (object["project"] as? String) ?? (object["cwd"] as? String)
        let project = rawProject.flatMap(sanitizedProjectName)
        let summary = project.map { "\(agent.displayName) · \($0)" }
            ?? "\(agent.displayName) notification"

        return CodexNotifyEvent(
            type: type,
            agent: agent,
            processID: processID,
            processStartIdentifier: processStartIdentifier,
            project: project,
            kind: kind,
            summary: summary,
            occurredAt: date(object["occurred_at"]),
            startedAt: date(object["started_at"]),
            ownerBundleID: (object["owner_bundle_id"] as? String).flatMap(sanitizedBundleID)
        )
    }

    static func date(_ value: Any?) -> Date? {
        guard let number = value as? NSNumber, number.doubleValue.isFinite,
              number.doubleValue > 0, number.doubleValue <= Date().timeIntervalSince1970 + 60 else { return nil }
        return Date(timeIntervalSince1970: number.doubleValue)
    }

    static func sanitizedBundleID(_ value: String) -> String? {
        guard value.count <= 200, !value.isEmpty,
              value.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains($0) }) else { return nil }
        return value
    }

    static func parsePositiveUInt64(_ value: Any?) -> UInt64? {
        let candidate: UInt64?
        switch value {
        case let number as NSNumber:
            let signed = number.int64Value
            candidate = signed > 0 ? UInt64(signed) : nil
        case let text as String:
            candidate = UInt64(text)
        default:
            candidate = nil
        }
        guard let candidate, candidate > 0 else { return nil }
        return candidate
    }

    static func parseProcessID(_ value: Any?) -> Int32? {
        let candidate: Int64?
        switch value {
        case let number as NSNumber:
            candidate = number.int64Value
        case let text as String:
            candidate = Int64(text)
        default:
            candidate = nil
        }
        guard let candidate, candidate > 0, candidate <= Int64(Int32.max) else { return nil }
        return Int32(candidate)
    }

    public static func sanitizedProjectName(_ value: String) -> String? {
        let trimmed = value.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let name = URL(fileURLWithPath: trimmed).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return String(name.prefix(80))
    }
}

public typealias ActivityEvent = CodexNotifyEvent

public extension SignalKind {
    /// Exact schema-1 vocabulary. Unknown names are rejected rather than guessed.
    static func fromNotifyType(_ type: String) -> SignalKind? {
        switch type.lowercased() {
        case "codexwave-agent-start", "codexwave-agent-resumed":
            return .running
        case "codexwave-agent-settled", "agent-turn-complete", "codexwave-agent-complete":
            return .success
        case "codexwave-session-shutdown":
            return .ended
        case "codexwave-approval-requested", "approval-requested", "agent-approval-requested":
            return .approval
        case "codexwave-agent-failed", "agent-turn-failed", "error", "turn-failed":
            return .failure
        default:
            return nil
        }
    }
}
