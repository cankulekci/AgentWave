import Foundation
import CodexWaveCore

@MainActor
final class NotifyListener {
    private var observer: NSObjectProtocol?
    private var deliveryTimer: Timer?
    private var drainScheduled = false
    private let directory: URL

    init(directory: URL = CodexNotifyHook.applicationSupportDirectory) { self.directory = directory }

    func start(handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void) {
        stop()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(CodexNotifyHook.pingName), object: nil, queue: .main
        ) { _ in
            Task { @MainActor [weak self] in self?.scheduleDrain(handler: handler) }
        }
        SignalEmitter.migrateLegacyMarkers(directory: directory)
        drainPendingEvents(handler: handler)
        restoreActiveEvents(handler: handler)
        // The notification is a wake-up hint; the private mailbox is authoritative.
        deliveryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.drainPendingEvents(handler: handler) }
        }
        deliveryTimer?.tolerance = 0.5
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        deliveryTimer?.invalidate()
        deliveryTimer = nil
    }

    private func scheduleDrain(handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void) {
        guard !drainScheduled else { return }
        drainScheduled = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard let self else { return }
            self.drainScheduled = false
            if self.observer != nil { self.drainPendingEvents(handler: handler) }
        }
    }

    func drainPendingEvents(handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void) {
        guard let urls = try? EventMailbox.files(in: directory) else { return }
        var events: [(URL, CodexNotifyEvent)] = []
        for url in urls where EventMailbox.isEvent(url.lastPathComponent) {
            guard let data = try? EventMailbox.read(url),
                  let json = String(data: data, encoding: .utf8), let event = CodexNotifyEvent.parse(json: json) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(event.occurredAt ?? modified) <= 300 { events.append((url, event)) }
            else { try? FileManager.default.removeItem(at: url) }
        }
        for (url, event) in events.sorted(by: { ($0.1.occurredAt ?? .distantPast) < ($1.1.occurredAt ?? .distantPast) }) {
            handler(event)
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Re-delivers live markers so running rows and pending approvals survive a relaunch.
    func restoreActiveEvents(handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void) {
        guard let urls = try? EventMailbox.files(in: directory) else { return }
        for url in urls where CodexNotifyHook.isActiveStateFileName(url.lastPathComponent) {
            guard !MarkerStore.isLegacyFileName(url.lastPathComponent),
                  var event = MarkerStore.read(url), event.isLifecycleSignal, MarkerStore.isLive(event),
                  let key = event.sessionKey, MarkerStore.fileName(for: key) == url.lastPathComponent else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            // Running rows reappear quietly; waiting approvals still deserve a signal.
            event.replayed = event.state != .waitingApproval
            handler(event)
        }
    }
}
