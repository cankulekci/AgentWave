import Foundation

/// Grok Build Desktop and the legacy Cursor CLI read `~/.cursor/hooks.json`.
/// Desktop's subagentStart hook expects a permission decision. Install only
/// the lifecycle hooks that can observe a turn without making that decision.
public enum CursorHookTranslator: HookTranslator {
    public static let source = IntegrationID.cursor
    public static let events = ["beforeSubmitPrompt", "postToolUse", "postToolUseFailure", "afterAgentResponse",
                                "stop", "sessionEnd"]

    public static func translate(_ input: [String: Any], context: HookContext) -> [String: Any]? {
        guard let name = (input["hook_event_name"] as? String) ?? context.eventName else { return nil }
        let session = input["conversation_id"]
        let turn = input["generation_id"]
        let cwd = (input["cwd"] as? String) ?? (input["workspace_roots"] as? [String])?.first
        let child = HookTranslators.firstString(input, ["subagent_id", "agent_id"])
        var event: RawEvent
        switch name {
        case "beforeSubmitPrompt", "postToolUse", "postToolUseFailure", "afterAgentResponse":
            event = RawEvent(integration: .cursor, state: .running).turn(turn)
        case "subagentStart":
            guard let child else { return nil }
            return RawEvent(integration: .cursor, state: .running).session(child).parent(session).pid(context.processID).cwd(cwd).fields
        case "subagentStop":
            guard let child else { return nil }
            return RawEvent(integration: .cursor, state: .completed).session(child).parent(session).pid(context.processID).cwd(cwd).fields
        case "stop":
            let state: SessionState
            switch (input["status"] as? String)?.lowercased() {
            case "aborted", "cancelled", "canceled": state = .cancelled
            case "error", "failed": state = .failed
            default: state = .completed
            }
            event = RawEvent(integration: .cursor, state: state).turn(turn)
        case "sessionEnd":
            event = RawEvent(integration: .cursor, state: .ended).shutdown()
        default:
            return nil
        }
        return event.session(session).pid(context.processID).cwd(cwd).fields
    }
}
