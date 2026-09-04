import Foundation

public struct CodexNotifyEvent: Equatable, Sendable {
    public var type: String
    public var project: String?
    public var kind: SignalKind
    public var summary: String

    public init(type: String, project: String?, kind: SignalKind, summary: String) {
        self.type = type
        self.project = project
        self.kind = kind
        self.summary = summary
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
        let project = (object["project"] as? String)
            ?? (object["cwd"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent }
        let summary = project.map { "Codex · \($0)" } ?? "Codex notification"

        return CodexNotifyEvent(
            type: type,
            project: project,
            kind: kind,
            summary: summary
        )
    }
}

public extension SignalKind {
    static func fromNotifyType(_ type: String) -> SignalKind? {
        let normalized = type.lowercased()
        switch normalized {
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
