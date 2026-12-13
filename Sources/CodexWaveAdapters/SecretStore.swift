import Foundation
import Security

/// Credentials host integrations need (pairing secrets, bearer tokens). Values
/// are never logged and never appear in an error.
public protocol SecretStore: Sendable {
    func read(_ account: String) throws -> String?
    func write(_ value: String, account: String) throws
    func delete(_ account: String) throws
}

public enum SecretStoreError: Error, Equatable, Sendable, LocalizedError {
    case keychain(OSStatus)
    case encoding

    public var errorDescription: String? {
        switch self {
        case .keychain: return "keychain access failed"
        case .encoding: return "the credential could not be encoded"
        }
    }
}

/// Generic passwords under one service, this device only, never synchronized.
public final class KeychainSecretStore: SecretStore {
    public static let defaultService = "com.codexwave.CodexWave.integrations"
    public let service: String

    public init(service: String = KeychainSecretStore.defaultService) {
        self.service = service
    }

    private func baseQuery(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any
        ]
    }

    public func read(_ account: String) throws -> String? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = kCFBooleanTrue
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        case errSecItemNotFound:
            return nil
        default:
            throw SecretStoreError.keychain(status)
        }
    }

    public func write(_ value: String, account: String) throws {
        guard let data = value.data(using: .utf8) else { throw SecretStoreError.encoding }
        let deletion = SecItemDelete(baseQuery(account) as CFDictionary)
        guard deletion == errSecSuccess || deletion == errSecItemNotFound else { throw SecretStoreError.keychain(deletion) }
        var attributes = baseQuery(account)
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        attributes[kSecAttrLabel as String] = "CodexWave integration credential"
        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw SecretStoreError.keychain(status) }
    }

    public func delete(_ account: String) throws {
        let status = SecItemDelete(baseQuery(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw SecretStoreError.keychain(status) }
    }
}

/// Test double. Records how often each account was written.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: String] = [:]
    public private(set) var writeCounts: [String: Int] = [:]

    public init(_ initial: [String: String] = [:]) {
        values = initial
    }

    public func read(_ account: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return values[account]
    }

    public func write(_ value: String, account: String) throws {
        lock.lock(); defer { lock.unlock() }
        values[account] = value
        writeCounts[account, default: 0] += 1
    }

    public func delete(_ account: String) throws {
        lock.lock(); defer { lock.unlock() }
        values.removeValue(forKey: account)
    }

    public var accounts: [String] {
        lock.lock(); defer { lock.unlock() }
        return values.keys.sorted()
    }
}
