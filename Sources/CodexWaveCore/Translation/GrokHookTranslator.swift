import Foundation

/// Grok hooks (`~/.grok/hooks/codexwave.json`). Payloads use camelCase
/// identifiers (`sessionId`, `promptId`). `StopCancelled` covers user
/// interrupts, declined permissions, and turn limits; `idle_prompt` arrives
/// about a minute after a turn settles and is only confirmation.
public enum GrokHookTranslator: HookTranslator {
    public static let source = IntegrationID.grok
    public static let events = ["UserPromptSubmit", "PostToolUse", "PostToolUseFailure", "Notification", "SubagentStart",
                                "SubagentStop", "Stop", "StopFailure", "StopCancelled", "SessionEnd"]
    public static let notificationMatcher = "permission_prompt"

    public static func translate(_ input: [String: Any], context: HookContext) -> [String: Any]? {
        guard let name = (input["hook_event_name"] as? String) ?? (input["hookEventName"] as? String) ?? context.eventName else { return nil }
        let session = input["sessionId"] ?? input["session_id"]
        let turn = input["promptId"] ?? input["prompt_id"]
        let cwd = HookTranslators.firstString(input, ["cwd", "workspaceRoot"])
        let child = HookTranslators.firstString(input, ["subagentId", "agentId", "agent_id"])
        var event: RawEvent
        switch name {
        case "UserPromptSubmit", "user_prompt_submit", "PostToolUse", "post_tool_use", "PostToolUseFailure", "post_tool_use_failure":
            event = RawEvent(integration: .grok, state: .running).turn(turn)
        case "Notification", "notification":
            let type = HookTranslators.firstString(input, ["notification_type", "notificationType", "type"])
            guard type == "permission_prompt" else { return nil }
            event = RawEvent(integration: .grok, state: .waitingApproval).turn(turn)
        case "SubagentStart", "subagent_start":
            guard let child else { return nil }
            return RawEvent(integration: .grok, state: .running).session(child).parent(session).pid(context.processID).cwd(cwd).fields
        case "SubagentStop", "subagent_stop":
            guard let child else { return nil }
            return RawEvent(integration: .grok, state: .completed).session(child).parent(session).pid(context.processID).cwd(cwd).fields
        case "Stop", "stop":
            event = RawEvent(integration: .grok, state: HookTranslators.stopHookActive(input) ? .finishing : .completed).turn(turn)
        case "StopFailure", "stop_failure":
            event = RawEvent(integration: .grok, state: .failed).turn(turn)
        case "StopCancelled", "stop_cancelled":
            event = RawEvent(integration: .grok, state: .cancelled).turn(turn)
        case "SessionEnd", "session_end":
            event = RawEvent(integration: .grok, state: .ended).shutdown()
        default:
            return nil
        }
        return event.session(session).pid(context.processID).cwd(cwd).fields
    }
}
