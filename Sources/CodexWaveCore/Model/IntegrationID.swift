import Foundation

public enum IntegrationRole: String, Codable, Sendable {
    case agent
    case host
}

/// Which lifecycle facts an integration can report. The Agents screen shows
/// these so a missing event is never mistaken for a missing session.
public struct IntegrationCapabilities: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let start = IntegrationCapabilities(rawValue: 1 << 0)
    public static let result = IntegrationCapabilities(rawValue: 1 << 1)
    public static let approval = IntegrationCapabilities(rawValue: 1 << 2)
    public static let input = IntegrationCapabilities(rawValue: 1 << 3)
    public static let subagents = IntegrationCapabilities(rawValue: 1 << 4)
    public static let cancellation = IntegrationCapabilities(rawValue: 1 << 5)

    public var labels: [String] {
        var result: [String] = []
        if contains(.start) { result.append("start") }
        if contains(.result) { result.append("result") }
        if contains(.cancellation) { result.append("cancel") }
        if contains(.approval) { result.append("approval") }
        if contains(.input) { result.append("input") }
        if contains(.subagents) { result.append("sub-agents") }
        return result
    }
}

/// Every tool CodexWave can follow. Agents run work directly; hosts run agents
/// on the user's behalf and are tracked through their own local API or plugin.
/// Raw values of the eight original agents are unchanged so saved preferences
/// and signal profiles keep their keys.
public enum IntegrationID: String, CaseIterable, Codable, Identifiable, Sendable {
    case claude
    case codex
    case pi
    case omp
    case hermes
    case antigravity
    case grok
    case cursor
    case opencode
    case t3code
    case orca
    case superset
    case paseo
    case agentOrchestrator = "agent-orchestrator"

    public var id: String { rawValue }

    public static var agents: [IntegrationID] { allCases.filter { $0.role == .agent } }
    public static var hosts: [IntegrationID] { allCases.filter { $0.role == .host } }

    public var role: IntegrationRole {
        switch self {
        case .claude, .codex, .pi, .omp, .hermes, .antigravity, .grok, .cursor, .opencode: return .agent
        case .t3code, .orca, .superset, .paseo, .agentOrchestrator: return .host
        }
    }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .pi: return "Pi"
        case .omp: return "OMP"
        case .hermes: return "Hermes"
        case .antigravity: return "Antigravity"
        case .grok: return "Grok Build Terminal"
        case .cursor: return "Grok Build Desktop"
        case .opencode: return "OpenCode"
        case .t3code: return "T3 Code"
        case .orca: return "Orca"
        case .superset: return "Superset"
        case .paseo: return "Paseo"
        case .agentOrchestrator: return "Agent Orchestrator"
        }
    }

    public var settingsLabel: String {
        switch self {
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity (agy)"
        default: return displayName
        }
    }

    /// Bundle identifiers of the desktop application that hosts sessions.
    /// A hook event whose owning app matches is governed by the host toggle.
    public var hostBundleIDs: [String] {
        switch self {
        case .t3code: return ["com.t3tools.t3code"]
        case .orca: return ["com.stablyai.orca"]
        case .superset: return ["com.superset.app", "sh.superset.desktop"]
        default: return []
        }
    }

    /// Executable names of a daemon host, used for process-ancestry attribution.
    public var daemonExecutableNames: [String] {
        switch self {
        case .paseo: return ["paseo"]
        case .agentOrchestrator: return ["agent-orchestrator", "ao"]
        default: return []
        }
    }

    public var capabilities: IntegrationCapabilities {
        switch self {
        case .claude: return [.start, .result, .approval, .input, .subagents]
        case .codex: return [.start, .result, .approval, .cancellation, .subagents]
        case .pi: return [.start, .result, .input, .cancellation]
        case .omp: return [.start, .result, .approval, .cancellation, .subagents]
        case .hermes: return [.start, .result, .approval, .cancellation, .subagents]
        case .antigravity: return [.start, .result]
        case .grok: return [.start, .result, .approval, .cancellation, .subagents]
        case .cursor: return [.start, .result, .cancellation]
        case .opencode: return [.start, .result, .approval, .cancellation, .subagents]
        case .t3code: return [.start, .result, .approval]
        case .orca: return [.start, .approval, .cancellation]
        case .superset: return [.start, .result]
        case .paseo: return [.start, .result, .approval, .cancellation]
        case .agentOrchestrator: return [.start, .result, .input]
        }
    }

    /// The eight agents that existed before 1.5.0 keep whatever the user
    /// selected. Everything newer starts disabled after an upgrade.
    public static let preservedOnUpgrade: Set<IntegrationID> = [
        .claude, .codex, .pi, .omp, .antigravity, .grok, .cursor, .opencode
    ]

    public var defaultEnabledOnFreshInstall: Bool { role == .agent }

    public static func hostIntegration(forBundleID bundleID: String?) -> IntegrationID? {
        guard let bundleID else { return nil }
        return hosts.first { $0.hostBundleIDs.contains(bundleID) }
    }

    public static func hostIntegration(forDaemonExecutable name: String) -> IntegrationID? {
        hosts.first { $0.daemonExecutableNames.contains(name) }
    }

    /// The process-matcher vocabulary for agents that still have one-shot CLI detection.
    public var watchedAgent: WatchedAgent? { WatchedAgent(rawValue: rawValue) }
}

public extension WatchedAgent {
    var integration: IntegrationID { IntegrationID(rawValue: rawValue) ?? .codex }
}
