import Combine
import Foundation
import CodexWaveCore
import os

/// What the Agents screen shows for one integration.
struct IntegrationRow: Identifiable, Equatable {
    var id: IntegrationID
    var enabled: Bool
    var status: InstallStatus?
    var connection: String?
    var liveVerifiedAt: Date?
    var message: String
    var configuration: String?
    var setupNote: String?
    var developmentBuild: Bool
    var host: HostRowState?

    var statusTitle: String {
        if let liveVerifiedAt { return "Live verified · \(Self.formatter.localizedString(for: liveVerifiedAt, relativeTo: Date()))" }
        if let host { return host.title }
        if let connection { return connection }
        return status?.title ?? "Not available in this build"
    }

    private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()
}

/// Owns install status, connection health, and live-verification records for
/// every integration. Hook integrations install configuration files; host
/// adapters are attached by the app once their module is available.
@MainActor
final class IntegrationRegistry: ObservableObject {
    @Published private(set) var statuses: [IntegrationID: InstallStatus] = [:]
    @Published private(set) var connections: [IntegrationID: String] = [:]
    @Published private(set) var messages: [IntegrationID: String] = [:]
    @Published private(set) var liveVerifiedAt: [IntegrationID: Date] = [:]
    @Published private(set) var hostStates: [IntegrationID: HostRowState] = [:]

    static let liveVerificationKey = "integrations.liveVerifiedAt"
    private let logger = Logger(subsystem: "com.codexwave.CodexWave", category: "Integrations")
    private let defaults: UserDefaults
    private(set) var hookIntegrations: [IntegrationID: any HookIntegration] = [:]
    var hookPath: String

    init(hookPath: String, hookIntegrations: [any HookIntegration], defaults: UserDefaults = .standard) {
        self.hookPath = hookPath
        self.defaults = defaults
        for integration in hookIntegrations { self.hookIntegrations[integration.id] = integration }
        if let saved = defaults.dictionary(forKey: Self.liveVerificationKey) as? [String: Double] {
            for (raw, time) in saved {
                if let id = IntegrationID(rawValue: raw) { liveVerifiedAt[id] = Date(timeIntervalSince1970: time) }
            }
        }
    }

    var isDevelopmentBuild: Bool { HookPathPolicy.verdict(hookPath: hookPath) == .developmentBuild }

    func register(_ integration: any HookIntegration) {
        hookIntegrations[integration.id] = integration
        refresh(integration.id)
    }

    func row(for id: IntegrationID, enabled: Bool) -> IntegrationRow {
        IntegrationRow(id: id, enabled: enabled, status: statuses[id], connection: connections[id],
                       liveVerifiedAt: liveVerifiedAt[id], message: messages[id] ?? "",
                       configuration: hookIntegrations[id]?.configurationDescription,
                       setupNote: hookIntegrations[id]?.setupNote, developmentBuild: isDevelopmentBuild,
                       host: hostStates[id])
    }

    func refreshAll() {
        for id in hookIntegrations.keys { refresh(id) }
    }

    func refresh(_ id: IntegrationID) {
        guard let integration = hookIntegrations[id] else { return }
        statuses[id] = integration.status(hookPath: hookPath)
    }

    func install(_ id: IntegrationID) {
        guard let integration = hookIntegrations[id] else { return }
        do {
            try HookPathPolicy.validateForInstall(hookPath: hookPath)
            let changed = try integration.install(hookPath: hookPath)
            messages[id] = changed ? "Installed. \(integration.setupNote)" : "Already installed."
            logger.log("Installed integration \(id.rawValue, privacy: .public)")
        } catch {
            messages[id] = "Could not install: \(error.localizedDescription)"
            logger.error("Install failed for \(id.rawValue, privacy: .public): \(error.localizedDescription)")
        }
        refresh(id)
    }

    func remove(_ id: IntegrationID) {
        guard let integration = hookIntegrations[id] else { return }
        do {
            let changed = try integration.remove(hookPath: hookPath)
            messages[id] = changed ? "Removed. Other hooks and settings were preserved." : "Nothing to remove."
            logger.log("Removed integration \(id.rawValue, privacy: .public)")
        } catch {
            messages[id] = "Could not remove: \(error.localizedDescription)"
            logger.error("Remove failed for \(id.rawValue, privacy: .public): \(error.localizedDescription)")
        }
        refresh(id)
    }

    func setHostState(_ id: IntegrationID, _ state: HostRowState) {
        hostStates[id] = state
    }

    func setConnection(_ id: IntegrationID, description: String?) {
        connections[id] = description
    }

    func setMessage(_ id: IntegrationID, _ message: String) {
        messages[id] = message
    }

    /// A well-formed event from the real tool is the only proof an integration works.
    func recordLiveEvent(_ id: IntegrationID) {
        let now = Date()
        if let last = liveVerifiedAt[id], now.timeIntervalSince(last) < 60 { return }
        liveVerifiedAt[id] = now
        var saved = defaults.dictionary(forKey: Self.liveVerificationKey) as? [String: Double] ?? [:]
        saved[id.rawValue] = now.timeIntervalSince1970
        defaults.set(saved, forKey: Self.liveVerificationKey)
    }

    func clearLiveVerification(_ id: IntegrationID) {
        liveVerifiedAt.removeValue(forKey: id)
        var saved = defaults.dictionary(forKey: Self.liveVerificationKey) as? [String: Double] ?? [:]
        saved.removeValue(forKey: id.rawValue)
        defaults.set(saved, forKey: Self.liveVerificationKey)
    }
}
