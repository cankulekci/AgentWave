import Foundation

/// What the helper knows about the process that invoked it.
public struct HookContext: Sendable {
    public var source: IntegrationID
    /// The agent process that owns the hook (an ancestor of the helper), when identified.
    public var processID: Int32?
    /// Event name supplied on the command line for tools whose payload omits it.
    public var eventName: String?

    public init(source: IntegrationID, processID: Int32? = nil, eventName: String? = nil) {
        self.source = source
        self.processID = processID
        self.eventName = eventName
    }
}

/// Converts one tool's hook payload into a raw schema-2 event for
/// `SignalEmitter.emit(raw:)`. Translators read only lifecycle fields; prompts,
/// transcripts, and tool input never leave the helper.
public protocol HookTranslator {
    static var source: IntegrationID { get }
    static func translate(_ input: [String: Any], context: HookContext) -> [String: Any]?
}

/// Builder for raw schema-2 objects. Values are hashed later by the emitter.
public struct RawEvent {
    public var fields: [String: Any]

    public init(integration: IntegrationID, state: SessionState, engine: IntegrationID? = nil) {
        fields = ["schema": 2, "integration": integration.rawValue, "state": state.rawValue]
        if let engine { fields["engine"] = engine.rawValue }
    }

    public func with(_ key: String, _ value: Any?) -> RawEvent {
        var copy = self
        if let value { copy.fields[key] = value }
        return copy
    }

    public func pid(_ pid: Int32?) -> RawEvent { with("pid", pid.map { Int($0) }) }
    public func cwd(_ cwd: Any?) -> RawEvent { with("cwd", cwd as? String) }
    public func session(_ id: Any?) -> RawEvent { with("session", RawEvent.identifier(id)) }
    public func turn(_ id: Any?) -> RawEvent { with("turn", RawEvent.identifier(id)) }
    public func parent(_ id: Any?) -> RawEvent { with("parent", RawEvent.identifier(id)) }
    public func request(_ id: Any?) -> RawEvent { with("request_id", RawEvent.identifier(id)) }
    public func shutdown() -> RawEvent { with("shutdown", true) }

    static func identifier(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        case let number as NSNumber: return number.stringValue
        default: return nil
        }
    }
}

public enum HookTranslators {
    /// Translators for tools that run a shell command with their own payload shape.
    public static func translate(source: IntegrationID, input: [String: Any], context: HookContext) -> [String: Any]? {
        switch source {
        case .claude: return ClaudeHookTranslator.translate(input, context: context)
        case .codex: return CodexHookTranslator.translate(input, context: context)
        case .cursor: return CursorHookTranslator.translate(input, context: context)
        case .grok: return GrokHookTranslator.translate(input, context: context)
        case .antigravity: return AntigravityHookTranslator.translate(input, context: context)
        case .pi, .omp, .opencode, .hermes, .paseo: return PluginEnvelope.translate(input, context: context)
        case .t3code, .orca, .superset, .agentOrchestrator: return nil
        }
    }

    static func firstString(_ input: [String: Any], _ keys: [String]) -> String? {
        for key in keys {
            if let value = input[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }

    static func stopHookActive(_ input: [String: Any]) -> Bool {
        (input["stop_hook_active"] as? Bool) ?? (input["stopHookActive"] as? Bool) ?? false
    }
}
