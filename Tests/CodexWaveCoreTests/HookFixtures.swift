import Foundation

/// Recorded-shape hook payloads for each tool, embedded as strings so the test
/// target needs no resource bundle. Field names follow each tool's documented
/// hook contract; values are fixtures and deliberately look like secrets so
/// leak checks are meaningful.
enum HookFixtures {
    static let cwd = "/Users/me/Projects/demo"

    static func object(_ json: String) -> [String: Any] {
        guard let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            fatalError("fixture is not a JSON object: \(json)")
        }
        return object
    }

    enum claude {
        static let userPromptSubmit = """
        {"session_id":"claude-sess-1","transcript_path":"/Users/me/.claude/projects/demo/transcript.jsonl","cwd":"\(cwd)",
         "permission_mode":"default","hook_event_name":"UserPromptSubmit","prompt":"secret prompt text","prompt_id":"claude-prompt-1"}
        """
        static let permissionRequest = """
        {"session_id":"claude-sess-1","transcript_path":"/Users/me/.claude/projects/demo/transcript.jsonl","cwd":"\(cwd)",
         "hook_event_name":"PermissionRequest","tool_name":"Bash","tool_input":{"command":"rm -rf secret-dir"},
         "tool_use_id":"toolu_01SECRET","prompt_id":"claude-prompt-1"}
        """
        static func notification(_ type: String) -> String {
            """
            {"session_id":"claude-sess-1","cwd":"\(cwd)","hook_event_name":"Notification","notification_type":"\(type)",
             "message":"secret notification message","prompt_id":"claude-prompt-1"}
            """
        }
        static let subagentStop = """
        {"session_id":"claude-sess-1","cwd":"\(cwd)","hook_event_name":"SubagentStop","agent_id":"claude-agent-7",
         "agent_type":"Explore","stop_hook_active":false,"last_assistant_message":"secret summary","agent_transcript_path":"/Users/me/x.jsonl"}
        """
        static func stop(active: Bool) -> String {
            """
            {"session_id":"claude-sess-1","cwd":"\(cwd)","hook_event_name":"Stop","stop_hook_active":\(active),
             "last_assistant_message":"secret final answer","prompt_id":"claude-prompt-1"}
            """
        }
        static let sessionEnd = """
        {"session_id":"claude-sess-1","cwd":"\(cwd)","hook_event_name":"SessionEnd","reason":"prompt_input_exit"}
        """
    }

    enum codex {
        static let userPromptSubmit = """
        {"session_id":"codex-thread-1","turn_id":"codex-turn-1","cwd":"\(cwd)","hook_event_name":"UserPromptSubmit",
         "prompt":"secret prompt text","model":"gpt-5-codex"}
        """
        static let permissionRequest = """
        {"session_id":"codex-thread-1","turn_id":"codex-turn-1","cwd":"\(cwd)","hook_event_name":"PermissionRequest",
         "tool_name":"shell","tool_input":{"command":["rm","-rf","secret"]},"tool_use_id":"codex-call-9"}
        """
        static let interrupt = """
        {"session_id":"codex-thread-1","turn_id":"codex-turn-1","cwd":"\(cwd)","hook_event_name":"Interrupt"}
        """
        static func stop(active: Bool) -> String {
            """
            {"session_id":"codex-thread-1","turn_id":"codex-turn-1","cwd":"\(cwd)","hook_event_name":"Stop",
             "stop_hook_active":\(active),"last_assistant_message":"secret final answer"}
            """
        }
        static let sessionEnd = """
        {"session_id":"codex-thread-1","cwd":"\(cwd)","hook_event_name":"SessionEnd","reason":"exit"}
        """
    }

    enum cursor {
        static let beforeSubmitPrompt = """
        {"conversation_id":"cursor-conv-1","generation_id":"cursor-gen-1","hook_event_name":"beforeSubmitPrompt",
         "workspace_roots":["\(cwd)"],"prompt":"secret prompt text","attachments":[]}
        """
        static func stop(_ status: String) -> String {
            """
            {"conversation_id":"cursor-conv-1","generation_id":"cursor-gen-1","hook_event_name":"stop",
             "workspace_roots":["\(cwd)"],"status":"\(status)","loop_count":0}
            """
        }
        static let beforeShellExecution = """
        {"conversation_id":"cursor-conv-1","generation_id":"cursor-gen-1","hook_event_name":"beforeShellExecution",
         "workspace_roots":["\(cwd)"],"command":"rm -rf secret","cwd":"\(cwd)"}
        """
        static let sessionEnd = """
        {"conversation_id":"cursor-conv-1","hook_event_name":"sessionEnd","workspace_roots":["\(cwd)"]}
        """
    }

    enum grok {
        static let userPromptSubmit = """
        {"hook_event_name":"UserPromptSubmit","sessionId":"grok-sess-1","promptId":"grok-prompt-1","cwd":"\(cwd)",
         "prompt":"secret prompt text"}
        """
        static let stopCancelled = """
        {"hook_event_name":"StopCancelled","sessionId":"grok-sess-1","promptId":"grok-prompt-1","cwd":"\(cwd)",
         "reason":"user_interrupt","last_assistant_message":"secret partial answer"}
        """
        static let stopFailure = """
        {"hook_event_name":"StopFailure","sessionId":"grok-sess-1","promptId":"grok-prompt-1","cwd":"\(cwd)",
         "error":"secret error text"}
        """
        static func notification(_ type: String) -> String {
            """
            {"hook_event_name":"Notification","sessionId":"grok-sess-1","promptId":"grok-prompt-1","cwd":"\(cwd)",
             "notification_type":"\(type)","message":"secret notification message"}
            """
        }
        /// The shape Grok hands to hooks it loads from ~/.claude/settings.json.
        static let claudeSettingsShape = """
        {"hookEventName":"Stop","hook_event_name":"Stop","sessionId":"grok-sess-1","promptId":"grok-prompt-1","cwd":"\(cwd)"}
        """
    }

    enum antigravity {
        /// No event name in the payload; the command carries `--event <Name>`.
        static let preInvocation = """
        {"conversationId":"ag-conv-1","workspacePaths":["\(cwd)"],"executionNum":3,"prompt":"secret prompt text",
         "message":"secret model message"}
        """
        static func stop(reason: String, fullyIdle: Bool) -> String {
            """
            {"conversationId":"ag-conv-1","workspacePaths":["\(cwd)"],"executionNum":3,"terminationReason":"\(reason)",
             "fullyIdle":\(fullyIdle),"last_assistant_message":"secret final answer"}
            """
        }
        static let postInvocation = """
        {"conversationId":"ag-conv-1","workspacePaths":["\(cwd)"],"executionNum":3,"tool_input":{"path":"/secret"}}
        """
    }
}
