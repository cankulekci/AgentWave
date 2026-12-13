import CryptoKit
import Darwin
import Foundation

/// Identity of one conversation. Several conversations can share a process,
/// so the process is only liveness evidence, never the key.
public struct SessionKey: Hashable, Codable, Sendable {
    /// The integration that owns the row (the host when the session is hosted).
    public var integration: IntegrationID
    /// Hashed host/daemon instance; for a direct CLI the process birth identity.
    public var instance: String
    /// Hashed provider session, thread, or conversation identifier.
    public var session: String
    /// Assigned by the tracker. A reused native identifier after a terminal
    /// result starts a new generation and therefore a new row.
    public var generation: Int

    public init(integration: IntegrationID, instance: String, session: String, generation: Int = 0) {
        self.integration = integration
        self.instance = instance
        self.session = session
        self.generation = generation
    }

    public var baseKey: String { "\(integration.rawValue)/\(instance)/\(session)" }
    public var key: String { "\(baseKey)/\(generation)" }

    /// Identity for a process-scan session. Nothing here is persisted, so the
    /// values stay readable.
    public static func process(_ agent: WatchedAgent, pid: Int32, birth: UInt64) -> SessionKey {
        SessionKey(integration: agent.integration, instance: "pid:\(pid):\(birth)", session: "pid:\(pid):\(birth)")
    }

    public static func processIdentityString(pid: Int32, birth: UInt64) -> String { "pid:\(pid):\(birth)" }
}

public enum IdentityHash {
    public static let length = 16

    /// HMAC-SHA256 over a domain-separated value, truncated to 16 hex digits.
    /// Inputs are never logged or stored.
    public static func hash(_ value: String, domain: String, salt: Data) -> String {
        let key = SymmetricKey(data: salt)
        var message = Data(domain.utf8)
        message.append(0)
        message.append(Data(value.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: key)
        return mac.map { String(format: "%02x", $0) }.joined().prefix(length).description
    }

    public static func isHashed(_ value: String) -> Bool {
        value.count == length && value.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("a"..."f").contains($0) }
    }
}

public enum IdentitySalt {
    public static let fileName = "id-salt"
    public static let byteCount = 32

    /// Reads the mailbox salt, creating it with private permissions when
    /// missing. Both the app and the helper call this; the file lives next to
    /// the events it protects.
    public static func load(directory: URL) throws -> Data {
        let url = directory.appendingPathComponent(fileName)
        if let data = try? EventMailbox.read(url), data.count == byteCount { return data }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        var bytes = [UInt8](repeating: 0, count: byteCount)
        guard SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes) == errSecSuccess else {
            throw CocoaError(.fileWriteUnknown)
        }
        let fd = Darwin.open(url.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        if fd < 0 {
            // Another process created it first.
            if errno == EEXIST, let data = try? EventMailbox.read(url), data.count == byteCount { return data }
            throw CocoaError(.fileWriteUnknown)
        }
        defer { Darwin.close(fd) }
        let written = bytes.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, byteCount) }
        guard written == byteCount else { throw CocoaError(.fileWriteUnknown) }
        return Data(bytes)
    }
}
