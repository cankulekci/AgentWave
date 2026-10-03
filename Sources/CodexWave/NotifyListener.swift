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
        for url in urls where CodexNotifyHook.payloadURL(for: url.lastPathComponent) != nil
            || url.lastPathComponent == CodexNotifyHook.legacyPayloadFileName {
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

    func restoreActiveEvents(handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void) {
        guard let urls = try? EventMailbox.files(in: directory) else { return }
        for url in urls where CodexNotifyHook.isActiveStateFileName(url.lastPathComponent) {
            guard let json = try? EventMailbox.readText(url), let event = CodexNotifyEvent.parse(json: json),
                  event.isLifecycleSignal, event.kind == .running || event.kind == .approval,
                  let pid = event.processID,
                  CodexNotifyHook.activeStateURL(agent: event.agent, processID: pid)?.lastPathComponent == url.lastPathComponent,
                  let birth = event.processStartIdentifier,
                  ProcessIdentity.startIdentifier(processID: pid) == birth else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            handler(event)
        }
    }
}
