import Foundation
import CodexWaveAdapters
import CodexWaveCore
import os

/// Row state for a host integration on the Agents screen.
struct HostRowState: Equatable {
    var health: AdapterHealth
    var supportsPairing: Bool

    var title: String {
        switch health {
        case .notInstalled: return "Not installed"
        case .installed: return "Installed, not connected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .failed(let reason): return "Connection failed: \(reason)"
        case .incompatible(let reason): return "Incompatible: \(reason)"
        }
    }
}

/// Bridges host adapters to the tracker and the registry. Adapters never see
/// the tracker; every closure lands here on the main actor.
@MainActor
final class HostAdapterCoordinator {
    private let logger = Logger(subsystem: "com.codexwave.CodexWave", category: "Hosts")
    private var adapters: [IntegrationID: any IntegrationAdapter] = [:]
    private let tracker: ActivityTracker
    private let registry: IntegrationRegistry
    private let isGoverned: (IntegrationID) -> Bool
    private var started: Set<IntegrationID> = []

    static func defaultAdapters() -> [any IntegrationAdapter] {
        [OrcaAdapter(), AgentOrchestratorAdapter(), SupersetAdapter(), T3CodeAdapter(), PaseoAdapter()]
    }

    init(adapters: [any IntegrationAdapter], tracker: ActivityTracker, registry: IntegrationRegistry,
         isGoverned: @escaping (IntegrationID) -> Bool) {
        self.tracker = tracker
        self.registry = registry
        self.isGoverned = isGoverned
        for adapter in adapters { attach(adapter) }
    }

    private func attach(_ adapter: any IntegrationAdapter) {
        let id = adapter.id
        adapters[id] = adapter
        adapter.onEvent = { [weak self] event in
            guard let self, self.isGoverned(id) else { return }
            if !event.replayed { self.registry.recordLiveEvent(id) }
            self.tracker.receive(event)
        }
        adapter.onSnapshot = { [weak self] events in
            guard let self, self.isGoverned(id) else { return }
            if events.contains(where: { !$0.replayed }) { self.registry.recordLiveEvent(id) }
            self.tracker.applySnapshot(integration: id, events: events)
        }
        adapter.onConnectionLost = { [weak self] in
            self?.tracker.markConnectionLost(integration: id)
        }
        adapter.onHealth = { [weak self] health in
            self?.registry.setHostState(id, HostRowState(health: health, supportsPairing: id == .t3code))
        }
        registry.setHostState(id, HostRowState(health: adapter.health, supportsPairing: id == .t3code))
        Task { [weak self] in
            let health = await adapter.probe()
            self?.registry.setHostState(id, HostRowState(health: health, supportsPairing: id == .t3code))
        }
    }

    /// Starts every enabled host; stops the rest.
    func sync(enabled: Set<IntegrationID>, watching: Bool) {
        for (id, adapter) in adapters {
            let shouldRun = watching && enabled.contains(id)
            if shouldRun, !started.contains(id) {
                adapter.start()
                started.insert(id)
                logger.log("Started host adapter \(id.rawValue, privacy: .public)")
            } else if !shouldRun, started.contains(id) {
                adapter.stop()
                started.remove(id)
                tracker.disable(id)
            }
        }
    }

    func perform(_ action: SetupAction, on id: IntegrationID) {
        guard let adapter = adapters[id] else { return }
        Task { [weak self] in
            let result = await adapter.perform(action)
            guard let self else { return }
            switch result {
            case .success:
                self.registry.setMessage(id, Self.successMessage(for: action))
                if case .connect = action, !self.started.contains(id) {
                    adapter.start()
                    self.started.insert(id)
                }
            case .failure(let error):
                self.registry.setMessage(id, "Could not complete: \(error.localizedDescription)")
            }
            self.registry.setHostState(id, HostRowState(health: adapter.health, supportsPairing: id == .t3code))
        }
    }

    private static func successMessage(for action: SetupAction) -> String {
        switch action {
        case .connect: return "Connecting. Sessions appear once the host reports them."
        case .disconnect: return "Disconnected."
        case .pair: return "Paired. The pairing secret is stored in Keychain."
        case .forget: return "Credentials removed from Keychain."
        }
    }
}
