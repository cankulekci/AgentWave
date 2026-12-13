import Foundation

/// Codex CLI hooks (`~/.codex/hooks.json`). Payloads carry `session_id` and a
/// turn-scoped `turn_id`; `Interrupt` is a cancellation, never a failure.
public enum CodexHookTranslator: HookTranslator {
    public static let source = IntegrationID.codex
    public static let events = ["UserPromptSubmit", "PreToolUse", "PermissionRequest", "PostToolUse", "SubagentStart",
                                "SubagentStop", "Stop", "Interrupt", "SessionEnd"]

    public static func translate(_ input: [String: Any], context: HookContext) -> [String: Any]? {
        guard let name = (input["hook_event_name"] as? String) ?? context.eventName else { return nil }
        let session = input["session_id"]
        let turn = input["turn_id"]
        let child = HookTranslators.firstString(input, ["agent_id", "subagent_id"])
        var event: RawEvent
        switch name {
        case "UserPromptSubmit", "PreToolUse", "PostToolUse":
            event = RawEvent(integration: .codex, state: .running).turn(turn)
        case "PermissionRequest":
            event = RawEvent(integration: .codex, state: .waitingApproval).turn(turn)
                .request(HookTranslators.firstString(input, ["tool_use_id", "call_id", "request_id"]))
        case "SubagentStart":
            guard let child else { return nil }
            return RawEvent(integration: .codex, state: .running).session(child).parent(session)
                .pid(context.processID).cwd(input["cwd"]).fields
        case "SubagentStop":
            guard let child else { return nil }
            return RawEvent(integration: .codex, state: .completed).session(child).parent(session)
                .pid(context.processID).cwd(input["cwd"]).fields
        case "Stop":
            event = RawEvent(integration: .codex, state: HookTranslators.stopHookActive(input) ? .finishing : .completed).turn(turn)
        case "Interrupt":
            event = RawEvent(integration: .codex, state: .cancelled).turn(turn)
        case "SessionEnd":
            event = RawEvent(integration: .codex, state: .ended).shutdown()
        default:
            return nil
        }
        if let child { event = event.session(child).parent(session) } else { event = event.session(session) }
        return event.pid(context.processID).cwd(input["cwd"]).fields
    }
}
