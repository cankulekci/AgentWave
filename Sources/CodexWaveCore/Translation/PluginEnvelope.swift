import Foundation

/// Events from CodexWave's own plugins (Pi, OMP, OpenCode, Hermes, Paseo).
/// The plugin already speaks schema 2 over stdin; this validates the envelope
/// and keeps only the known keys. The declared integration must match the
/// `--source` the plugin was installed with.
public enum PluginEnvelope {
    public static let allowedKeys: Set<String> = [
        "schema", "integration", "engine", "instance", "session", "engine_session", "turn", "parent",
        "request_id", "state", "pid", "cwd", "project", "shutdown"
    ]

    public static func translate(_ input: [String: Any], context: HookContext) -> [String: Any]? {
        guard (input["schema"] as? NSNumber)?.intValue == 2,
              let integration = input["integration"] as? String,
              integration.lowercased() == context.source.rawValue,
              let state = input["state"] as? String,
              SessionState(rawValue: state.lowercased()) != nil else { return nil }
        var output: [String: Any] = [:]
        for (key, value) in input where allowedKeys.contains(key) { output[key] = value }
        if output["pid"] == nil, let pid = context.processID { output["pid"] = Int(pid) }
        return output
    }
}
