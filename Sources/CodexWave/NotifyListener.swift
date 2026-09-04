import Foundation
import CodexWaveCore
import Darwin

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
        restoreActiveEvents(handler: handler)
    }

    func stop() {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
            self.observer = nil
        }
    }

    func restoreActiveEvents(
        handler: @escaping @MainActor @Sendable (CodexNotifyEvent) -> Void
    ) {
        let directory = CodexNotifyHook.applicationSupportDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        ) else { return }

        for url in urls where CodexNotifyHook.isActiveStateFileName(url.lastPathComponent) {
            guard let json = try? String(contentsOf: url, encoding: .utf8),
                  let event = CodexNotifyEvent.parse(json: json),
                  event.isLifecycleSignal,
                  event.kind == .running,
                  let processID = event.processID,
                  CodexNotifyHook.activeStateURL(agent: event.agent, processID: processID) == url,
                  LifecycleActivityPolicy.shouldRemainActive(
                    agent: event.agent,
                    processID: processID,
                    processAlive: Self.isProcessAlive(processID),
                    stateFileExists: FileManager.default.fileExists(atPath: url.path),
                    expectedProcessStartIdentifier: event.processStartIdentifier,
                    currentProcessStartIdentifier: ProcessIdentity.startIdentifier(processID: processID)
                  ) else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            handler(event)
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

    private static func isProcessAlive(_ processID: Int32) -> Bool {
        if Darwin.kill(processID, 0) == 0 {
            return true
        }
        return errno == EPERM
    }
}
