import CryptoKit
import Foundation

/// Active-session marker files. One marker per conversation, named after the
/// hashed session key so many conversations in one process never collide.
public enum MarkerStore {
    public static let prefix = CodexNotifyHook.activeStateFilePrefix

    public static func fileName(for key: SessionKey) -> String {
        let digest = SHA256.hash(data: Data(key.baseKey.utf8))
        let hash = digest.map { String(format: "%02x", $0) }.joined().prefix(IdentityHash.length)
        return "\(prefix)\(key.integration.rawValue)-\(hash).json"
    }

    public static func url(for key: SessionKey, directory: URL) -> URL {
        directory.appendingPathComponent(fileName(for: key))
    }

    /// Schema-1 markers were `active-<agent>-<pid>.json`.
    public static func isLegacyFileName(_ name: String) -> Bool {
        guard CodexNotifyHook.isActiveStateFileName(name) else { return false }
        let body = name.dropFirst(prefix.count).dropLast(".json".count)
        guard let separator = body.lastIndex(of: "-") else { return false }
        let pid = body[body.index(after: separator)...]
        return !pid.isEmpty && pid.allSatisfy(\.isNumber)
    }

    public static func read(_ url: URL) -> CodexNotifyEvent? {
        guard let text = try? EventMailbox.readText(url) else { return nil }
        return CodexNotifyEvent.parse(json: text)
    }

    /// A marker is live only while its process is alive with the same birth
    /// identity and it describes an active state.
    public static func isLive(_ event: CodexNotifyEvent) -> Bool {
        guard event.state.isActive, let pid = event.processID, let birth = event.processStartIdentifier else { return false }
        return ProcessIdentity.startIdentifier(processID: pid) == birth
    }
}
