import Foundation
import CodexWaveCore

@MainActor
final class NotifyListener {
    private var observer: NSObjectProtocol?

    func start(handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void) {
        stop()
        removeStalePayloads()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(CodexNotifyHook.pingName),
            object: nil,
            queue: .main
        ) { notification in
            let fileName = notification.object as? String
            Task { @MainActor [fileName] in
                let url = fileName.flatMap(CodexNotifyHook.payloadURL(for:))
                    ?? CodexNotifyHook.legacyPayloadURL
                defer { try? FileManager.default.removeItem(at: url) }

                guard let json = try? String(contentsOf: url, encoding: .utf8),
                      let event = CodexNotifyEvent.parse(json: json) else {
                    return
                }
                handler(event)
            }
        }
    }

    func stop() {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
            self.observer = nil
        }
    }

    private func removeStalePayloads() {
        let directory = CodexNotifyHook.applicationSupportDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return }

        for url in urls where url.lastPathComponent.hasPrefix(CodexNotifyHook.payloadFilePrefix) {
            try? FileManager.default.removeItem(at: url)
        }
        try? FileManager.default.removeItem(at: CodexNotifyHook.legacyPayloadURL)
    }
}
