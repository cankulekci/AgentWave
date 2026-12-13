import Foundation

/// Antigravity hooks (`~/.gemini/config/hooks.json`). The payload carries no
/// event name, so the hook command passes `--event <Name>`. `PostInvocation`
/// is the end of one model call, not of the task; only `Stop` ends a turn.
/// The hook contract has no user-approval event.
public enum AntigravityHookTranslator: HookTranslator {
    public static let source = IntegrationID.antigravity
    public static let events = ["PreInvocation", "PreToolUse", "PostToolUse", "Stop"]

    public static func translate(_ input: [String: Any], context: HookContext) -> [String: Any]? {
        guard let name = context.eventName ?? (input["hook_event_name"] as? String) ?? (input["hookEventName"] as? String) else { return nil }
        let session = input["conversationId"] ?? input["conversation_id"]
        let cwd = (input["workspacePaths"] as? [String])?.first ?? (input["cwd"] as? String)
        var event: RawEvent
        switch name {
        case "PreInvocation", "PreToolUse", "PostToolUse":
            event = RawEvent(integration: .antigravity, state: .running)
        case "Stop":
            let reason = (input["terminationReason"] as? String)?.lowercased()
            let fullyIdle = (input["fullyIdle"] as? Bool) ?? true
            let state: SessionState
            switch reason {
            case "error", "max_steps_exceeded": state = .failed
            case "cancelled", "canceled", "user_cancelled": state = .cancelled
            default: state = fullyIdle ? .completed : .finishing
            }
            event = RawEvent(integration: .antigravity, state: state).turn(input["executionNum"])
        default:
            return nil
        }
        return event.session(session).pid(context.processID).cwd(cwd).fields
    }
}
