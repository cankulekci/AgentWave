import Foundation
import CodexWaveCore

@main
enum CodexWaveHookMain {
    static func main() {
        let json = CommandLine.arguments.dropFirst().last ?? "{}"
        guard let payload = CodexNotifyHook.sanitizedPayloadData(from: json) else {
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
