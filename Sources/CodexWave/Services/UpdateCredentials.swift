import Foundation
import Security
import CodexWaveCore

enum UpdateCredentialSource: String, CaseIterable, Identifiable {
    case githubCLI = "GitHub CLI"
    case keychain = "Saved token"
    var id: String { rawValue }
}

enum UpdateCredentials {
    private static let service = "com.codexwave.CodexWave.github-updates"
    private static let account = "github.com/cankulekci/CodexWave"

    static func load(source: UpdateCredentialSource) throws -> String {
        switch source {
        case .githubCLI: return try loadFromCLI()
        case .keychain:
            var query = baseQuery
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
                  let data = result as? Data, let token = String(data: data, encoding: .utf8) else {
                throw GitHubUpdateError.keychain
            }
            try GitHubUpdateChannel.validateToken(token)
            return token
        }
    }

    static func save(_ token: String) throws {
        try GitHubUpdateChannel.validateToken(token)
        let changes = [kSecValueData as String: Data(token.utf8)]
        let result = SecItemUpdate(baseQuery as CFDictionary, changes as CFDictionary)
        if result == errSecItemNotFound {
            var item = baseQuery
            item[kSecValueData as String] = Data(token.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw GitHubUpdateError.keychain }
        } else if result != errSecSuccess { throw GitHubUpdateError.keychain }
    }

    static func remove() throws {
        let result = SecItemDelete(baseQuery as CFDictionary)
        guard result == errSecSuccess || result == errSecItemNotFound else { throw GitHubUpdateError.keychain }
    }

    private static var baseQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account, kSecAttrSynchronizable as String: false]
    }

    private static func loadFromCLI() throws -> String {
        let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        guard let executable = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw GitHubUpdateError.missingCLI
        }
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["auth", "token", "--hostname", "github.com"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(15)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning {
            process.terminate()
            throw GitHubUpdateError.timedOut
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0, data.count <= 2048,
              let value = String(data: data, encoding: .utf8) else { throw GitHubUpdateError.signedOut }
        let token = value.trimmingCharacters(in: .whitespacesAndNewlines)
        try GitHubUpdateChannel.validateToken(token)
        return token
    }
}
