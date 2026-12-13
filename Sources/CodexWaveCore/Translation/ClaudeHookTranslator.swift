import Foundation

/// Claude Code hooks (`~/.claude/settings.json`). Grok also executes this
/// file's hooks with its own camelCase payload, which is rejected here so a
/// Grok turn never shows up as Claude.
public enum ClaudeHookTranslator: HookTranslator {
    public static let source = IntegrationID.claude
    public static let events = ["UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse", "PostToolUseFailure",
                                "Notification", "ElicitationResult", "SubagentStart", "SubagentStop", "Stop", "StopFailure", "SessionEnd"]
    public static let notificationMatcher = "permission_prompt|elicitation_dialog|elicitation_url_dialog|agent_needs_input|idle_prompt"

    public static func translate(_ input: [String: Any], context: HookContext) -> [String: Any]? {
        guard input["hookEventName"] == nil, input["sessionId"] == nil, input["promptId"] == nil,
              let name = (input["hook_event_name"] as? String) ?? context.eventName else { return nil }
        let session = input["session_id"]
        let turn = input["prompt_id"]
        let child = input["agent_id"] as? String
        var event: RawEvent
        switch name {
        case "UserPromptSubmit":
            event = RawEvent(integration: .claude, state: .running).turn(turn)
        case "PreToolUse", "PostToolUse", "PostToolUseFailure", "ElicitationResult":
            // A failing tool call is still the agent working; only StopFailure ends the turn.
            event = RawEvent(integration: .claude, state: .running).turn(turn)
        case "PermissionRequest":
            event = RawEvent(integration: .claude, state: .waitingApproval).turn(turn).request(input["tool_use_id"])
        case "Notification":
            switch input["notification_type"] as? String {
            case "permission_prompt", "elicitation_dialog", "elicitation_url_dialog":
                event = RawEvent(integration: .claude, state: .waitingApproval).turn(turn)
            case "agent_needs_input", "idle_prompt":
                event = RawEvent(integration: .claude, state: .waitingInput).turn(turn)
            default:
                return nil
            }
        case "SubagentStart":
            guard let child else { return nil }
            event = RawEvent(integration: .claude, state: .running).session(child).parent(session)
            return event.pid(context.processID).cwd(input["cwd"]).fields
        case "SubagentStop":
            guard let child else { return nil }
            event = RawEvent(integration: .claude, state: .completed).session(child).parent(session)
            return event.pid(context.processID).cwd(input["cwd"]).fields
        case "Stop":
            // A continuing stop hook means the turn is not over yet.
            event = RawEvent(integration: .claude, state: HookTranslators.stopHookActive(input) ? .finishing : .completed).turn(turn)
        case "StopFailure":
            event = RawEvent(integration: .claude, state: .failed).turn(turn)
        case "SessionEnd":
            event = RawEvent(integration: .claude, state: .ended).shutdown()
        default:
            return nil
        }
        if let child {
            // Tool events inside a sub-agent belong to the child row, never the parent.
            event = event.session(child).parent(session)
        } else {
            event = event.session(session)
        }
        return event.pid(context.processID).cwd(input["cwd"]).fields
    }
}
