import Foundation
import Security

enum LegacyUpdateSettings {
    static func removeAuthentication() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "updates.removedAuthentication") else { return }
        defaults.removeObject(forKey: "updates.credentialSource")
        defaults.removeObject(forKey: "updates.lastAttempt")
        // Only remove the optional token saved by the 1.4.0/1.4.1 previews.
        // The maintainer's separate update-signing key is never touched.
        Task.detached(priority: .utility) {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: "com.codexwave.CodexWave.github-updates",
                kSecAttrAccount as String: "github.com/cankulekci/CodexWave",
                kSecAttrSynchronizable as String: false,
                kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
            ]
            let result = SecItemDelete(query as CFDictionary)
            if result == errSecSuccess || result == errSecItemNotFound {
                UserDefaults.standard.set(true, forKey: "updates.removedAuthentication")
            }
        }
    }
}
