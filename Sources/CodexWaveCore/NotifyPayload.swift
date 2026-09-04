import Foundation

public struct CodexNotifyEvent: Equatable, Sendable {
    public var type: String
    public var agent: WatchedAgent
    public var processID: Int32?
    public var processStartIdentifier: UInt64?
    public var project: String?
    public var kind: SignalKind
    public var summary: String

    public init(
        type: String,
        agent: WatchedAgent = .codex,
        processID: Int32? = nil,
        processStartIdentifier: UInt64? = nil,
        project: String?,
        kind: SignalKind,
        summary: String
    ) {
        self.type = type
        self.agent = agent
        self.processID = processID
        self.processStartIdentifier = processStartIdentifier
        self.project = project
        self.kind = kind
        self.summary = summary
    }

    public var isLifecycleSignal: Bool {
        agent.usesLifecycleSignals && type.lowercased().hasPrefix("codexwave-")
    }

    public static func parse(json: String) -> CodexNotifyEvent? {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return parse(object: object)
    }

    public static func parse(object: [String: Any]) -> CodexNotifyEvent? {
        let type = (object["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !type.isEmpty else { return nil }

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
            summary: summary
        )
    }

    private static func parsePositiveUInt64(_ value: Any?) -> UInt64? {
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

    private static func parseProcessID(_ value: Any?) -> Int32? {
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

    private static func sanitizedProjectName(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let name = URL(fileURLWithPath: trimmed).lastPathComponent
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        return String(name.prefix(80))
    }
}

public extension SignalKind {
    static func fromNotifyType(_ type: String) -> SignalKind? {
        let normalized = type.lowercased()
        switch normalized {
        case "codexwave-agent-start":
            return .running
        case "codexwave-agent-settled":
            return .ended
        case "codexwave-session-shutdown":
            return .ended
        case "agent-turn-complete":
            return .success
        case "approval-requested", "agent-approval-requested":
            return .approval
        case "agent-turn-failed", "error", "turn-failed":
            return .failure
        default:
            if normalized.contains("fail") || normalized.contains("error") {
                return .failure
            }
            if normalized.contains("approv") {
                return .approval
            }
            if normalized.contains("complete") || normalized.contains("finished") {
                return .success
            }
            return nil
        }
    }
}
