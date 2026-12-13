import CodexWaveCore
import Foundation

/// Where a host integration stands. Adapters publish this; the Agents screen shows it.
public enum AdapterHealth: Equatable, Sendable {
    case notInstalled
    case installed
    case connecting
    case connected(since: Date)
    case failed(String)
    case incompatible(String)

    public var isConnected: Bool {
        if case .connected = self { return true }
        return false
    }
}

/// User-driven setup steps an adapter may support.
public enum SetupAction: Equatable, Sendable {
    case connect
    case disconnect
    case pair(code: String)
    case forget
}

/// Errors adapters surface. Every description is a fixed string: no identifiers,
/// tokens, paths, or server messages ever travel through an error.
public enum AdapterError: Error, Equatable, Sendable, LocalizedError {
    case unsupportedAction
    case notInstalled
    case notConnected
    case remoteEndpoint
    case incompatibleContract
    case invalidResponse
    case unauthorized
    case secretUnavailable
    case commandFailed

    public var errorDescription: String? {
        switch self {
        case .unsupportedAction: return "this action is not supported by the integration"
        case .notInstalled: return "the integration is not installed"
        case .notConnected: return "the integration is not connected"
        case .remoteEndpoint: return "remote endpoints are not allowed"
        case .incompatibleContract: return "the integration speaks an unsupported protocol version"
        case .invalidResponse: return "the integration returned an unexpected response"
        case .unauthorized: return "the integration rejected the stored credential"
        case .secretUnavailable: return "no credential is stored for the integration"
        case .commandFailed: return "the integration command failed"
        }
    }
}

/// One host integration (T3 Code, Orca, Superset, Paseo, Agent Orchestrator).
/// Adapters never talk to the tracker: they emit through closures that the app
/// wires to `ActivityTracker.receive`, `applySnapshot`, and `markConnectionLost`.
@MainActor
public protocol IntegrationAdapter: AnyObject {
    var id: IntegrationID { get }
    var health: AdapterHealth { get }
    var onEvent: ((CodexNotifyEvent) -> Void)? { get set }
    var onSnapshot: (([CodexNotifyEvent]) -> Void)? { get set }
    var onConnectionLost: (() -> Void)? { get set }
    var onHealth: ((AdapterHealth) -> Void)? { get set }
    /// Is the tool installed / reachable? Never opens a connection.
    func probe() async -> AdapterHealth
    /// Idempotent; begins supervising the connection.
    func start()
    func stop()
    func perform(_ action: SetupAction) async -> Result<Void, Error>
}

/// Hashes every native identifier before it reaches an event. The salt is the
/// mailbox salt so host rows and hook rows for the same conversation agree.
public struct HostIdentityHasher: Sendable {
    public let salt: Data

    public init(salt: Data) { self.salt = salt }

    public init(directory: URL) throws {
        salt = try IdentitySalt.load(directory: directory)
    }

    public func instance(_ raw: String) -> String { IdentityHash.hash(raw, domain: "instance", salt: salt) }
    public func session(_ raw: String) -> String { IdentityHash.hash(raw, domain: "session", salt: salt) }
    public func engineSession(_ raw: String) -> String { IdentityHash.hash(raw, domain: "engine_session", salt: salt) }
    public func turn(_ raw: String) -> String { IdentityHash.hash(raw, domain: "turn", salt: salt) }
    public func request(_ raw: String) -> String { IdentityHash.hash(raw, domain: "request_id", salt: salt) }
    public func parent(_ raw: String) -> String { IdentityHash.hash(raw, domain: "session", salt: salt) }
}

/// Builds schema-2 host events with hashed identifiers and `source = .host`.
public struct HostEventFactory: Sendable {
    public let integration: IntegrationID
    public let hasher: HostIdentityHasher

    public init(integration: IntegrationID, hasher: HostIdentityHasher) {
        self.integration = integration
        self.hasher = hasher
    }

    public init(integration: IntegrationID, saltDirectory: URL) throws {
        self.init(integration: integration, hasher: try HostIdentityHasher(directory: saltDirectory))
    }

    /// `project` is sanitized to its last path component; nothing else from a
    /// path survives. Raw identifiers are hashed and never stored.
    public func make(
        state: SessionState,
        rawInstance: String,
        rawSession: String,
        engine: IntegrationID? = nil,
        rawEngineSession: String? = nil,
        rawTurn: String? = nil,
        rawParent: String? = nil,
        rawRequestID: String? = nil,
        sequence: UInt64? = nil,
        project: String? = nil,
        occurredAt: Date? = nil,
        startedAt: Date? = nil,
        replayed: Bool = false
    ) -> CodexNotifyEvent {
        var event = CodexNotifyEvent(
            type: "state:\(state.rawValue)",
            schema: 2,
            integration: integration,
            engine: engine,
            hostIntegration: nil,
            instance: hasher.instance(rawInstance),
            session: hasher.session(rawSession),
            engineSession: rawEngineSession.map(hasher.engineSession),
            turn: rawTurn.map(hasher.turn),
            parent: rawParent.map(hasher.parent),
            requestID: rawRequestID.map(hasher.request),
            sequence: sequence,
            state: state,
            processID: nil,
            processStartIdentifier: nil,
            project: project.flatMap(CodexNotifyEvent.sanitizedProjectName),
            occurredAt: occurredAt,
            startedAt: startedAt
        )
        event.source = .host
        event.replayed = replayed
        return event
    }
}

extension HostEventFactory {
    /// A terminal event for a row whose native id is no longer available; the
    /// adapter only kept the hashed session key.
    func make(state: SessionState, rawInstance: String, hashedSession: String, engine: IntegrationID? = nil,
              project: String? = nil, replayed: Bool = false) -> CodexNotifyEvent {
        var event = make(state: state, rawInstance: rawInstance, rawSession: hashedSession, engine: engine,
                         project: project, replayed: replayed)
        event.session = hashedSession
        return event
    }
}

/// Maps the provider / harness / agent names hosts report onto the agents
/// CodexWave knows. Unknown names yield `nil` so the row shows the host only.
public enum EngineMapping {
    private static let table: [String: IntegrationID] = [
        "claude": .claude, "claude-code": .claude, "claude_code": .claude, "claudecode": .claude, "claude-acp": .claude,
        "codex": .codex, "codex-acp": .codex,
        "pi": .pi,
        "omp": .omp,
        "grok": .grok,
        "opencode": .opencode, "opencode-v2": .opencode,
        "cursor": .cursor, "cursor-agent": .cursor,
        "antigravity": .antigravity, "agy": .antigravity,
        "hermes": .hermes
    ]

    public static func integration(for name: String?) -> IntegrationID? {
        guard let name else { return nil }
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return nil }
        if let exact = table[key] { return exact }
        // Instance ids such as `codex-2` or `claude:work` carry the provider as a prefix.
        for separator in ["-", "_", ":", "/", "."] {
            if let prefix = key.components(separatedBy: separator).first, prefix != key, let match = table[prefix] {
                return match
            }
        }
        return nil
    }
}

/// Keeps the native-to-hashed mapping an adapter needs between polls: only the
/// derived state and the hashed key, never the raw identifier.
struct TrackedRow: Equatable {
    var state: SessionState
    var turn: String?
}

/// Parses ISO-8601 timestamps and epoch milliseconds the way hosts send them.
enum HostDate {
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let plain: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    static func parse(_ value: Any?) -> Date? {
        switch value {
        case let text as String:
            return fractional.date(from: text) ?? plain.date(from: text)
        case let number as NSNumber:
            let raw = number.doubleValue
            guard raw.isFinite, raw > 0 else { return nil }
            // Epoch milliseconds are far larger than any plausible seconds value.
            return Date(timeIntervalSince1970: raw > 1e11 ? raw / 1000 : raw)
        default:
            return nil
        }
    }
}
