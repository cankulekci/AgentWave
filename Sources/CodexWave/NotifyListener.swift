import Foundation
import CodexWaveCore

@MainActor
final class NotifyListener {
    private var observer: NSObjectProtocol?
    private var deliveryTimer: Timer?

    func start(handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void) {
        stop()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(CodexNotifyHook.pingName), object: nil, queue: .main
        ) { _ in
            Task { @MainActor [weak self] in self?.drainPendingEvents(handler: handler) }
        }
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

    private func drainPendingEvents(handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void) {
        let directory = CodexNotifyHook.applicationSupportDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        var events: [(URL, CodexNotifyEvent)] = []
        for url in urls where CodexNotifyHook.payloadURL(for: url.lastPathComponent) != nil
            || url.lastPathComponent == CodexNotifyHook.legacyPayloadFileName {
            guard let data = try? Data(contentsOf: url), data.count < 16_384,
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

    func restoreActiveEvents(handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void) {
        let directory = CodexNotifyHook.applicationSupportDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in urls where CodexNotifyHook.isActiveStateFileName(url.lastPathComponent) {
            guard let json = try? String(contentsOf: url), let event = CodexNotifyEvent.parse(json: json),
                  event.isLifecycleSignal, event.kind == .running || event.kind == .approval,
                  let pid = event.processID,
                  CodexNotifyHook.activeStateURL(agent: event.agent, processID: pid) == url,
                  let birth = event.processStartIdentifier,
                  ProcessIdentity.startIdentifier(processID: pid) == birth else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            handler(event)
        }
    }
}
