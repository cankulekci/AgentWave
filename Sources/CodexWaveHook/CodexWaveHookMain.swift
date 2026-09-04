import Foundation
import CodexWaveCore

@main
enum CodexWaveHookMain {
    static func main() {
        let json = CommandLine.arguments.dropFirst().last ?? "{}"
        guard let payload = CodexNotifyHook.sanitizedPayloadData(from: json),
              let sanitizedJSON = String(data: payload, encoding: .utf8),
              let event = CodexNotifyEvent.parse(json: sanitizedJSON) else {
            return
        }

        let directory = CodexNotifyHook.applicationSupportDirectory
        let fileName = CodexNotifyHook.makePayloadFileName()
        guard let payloadURL = CodexNotifyHook.payloadURL(for: fileName) else { return }

        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700],
                ofItemAtPath: directory.path
            )

            if event.isLifecycleSignal,
               let processID = event.processID,
               let stateURL = CodexNotifyHook.activeStateURL(
                   agent: event.agent,
                   processID: processID
               ) {
                if event.kind == .running {
                    if FileManager.default.fileExists(atPath: stateURL.path) {
                        try FileManager.default.removeItem(at: stateURL)
                    }
                    guard let processStartIdentifier = ProcessIdentity.startIdentifier(processID: processID),
                          let statePayload = CodexNotifyHook.lifecycleStatePayloadData(
                              from: payload,
                              processStartIdentifier: processStartIdentifier
                          ) else {
                        return
                    }
                    try statePayload.write(to: stateURL, options: .atomic)
                    try FileManager.default.setAttributes(
                        [.posixPermissions: 0o600],
                        ofItemAtPath: stateURL.path
                    )
                } else if FileManager.default.fileExists(atPath: stateURL.path) {
                    try FileManager.default.removeItem(at: stateURL)
                }
            }

            try payload.write(to: payloadURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: payloadURL.path)

            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name(CodexNotifyHook.pingName),
                object: fileName,
                userInfo: nil,
                deliverImmediately: true
            )
        } catch {
            try? FileManager.default.removeItem(at: payloadURL)
        }
    }
}
