import Foundation

/// Pure decisions about persisted preferences. The app applies them to
/// `UserDefaults`; tests exercise them directly.
public enum SettingsMigration {
    public static let schemaVersion = 2
    public static let enabledIntegrationsKey = "enabledIntegrations"
    public static let legacyEnabledAgentsKey = "enabledAgents"
    public static let schemaVersionKey = "integrationsSchemaVersion"

    /// Enabled integrations after an upgrade or fresh install.
    /// - A saved `enabledAgents` list keeps the eight original agents' choices;
    ///   every newer integration starts off.
    /// - Without a saved list, agents start on and hosts start off.
    public static func enabledIntegrations(legacyEnabledAgents: [String]?) -> Set<String> {
        guard let legacyEnabledAgents else {
            return Set(IntegrationID.allCases.filter(\.defaultEnabledOnFreshInstall).map(\.rawValue))
        }
        return Set(legacyEnabledAgents.compactMap { raw in
            guard let id = IntegrationID(rawValue: raw), IntegrationID.preservedOnUpgrade.contains(id) else { return nil }
            return id.rawValue
        })
    }

    /// Drops stored selections that no longer name an integration.
    public static func sanitizedEnabledIntegrations(_ saved: [String]) -> Set<String> {
        Set(saved.filter { IntegrationID(rawValue: $0) != nil })
    }
}
