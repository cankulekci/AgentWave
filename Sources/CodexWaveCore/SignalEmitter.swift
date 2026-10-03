import Foundation
import Darwin

public enum SignalEmitter {
    /// Serializes marker updates and events. Only metadata reaches disk.
    @discardableResult
    public static func emit(json: String, directory: URL = CodexNotifyHook.applicationSupportDirectory) throws -> Bool {
        guard let sanitized = CodexNotifyHook.sanitizedPayloadData(from: json),
              var object = try JSONSerialization.jsonObject(with: sanitized) as? [String: Any],
              let event = CodexNotifyEvent.parse(object: object) else { return false }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let lockURL = directory.appendingPathComponent("events.lock")
        let fd = Darwin.open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { Darwin.close(fd) }
        let deadline = Date().addingTimeInterval(1)
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK, Date() < deadline else { throw CocoaError(.fileWriteUnknown) }
            usleep(1_000)
        }
        defer { flock(fd, LOCK_UN) }

        let marker = event.isLifecycleSignal && (event.kind == .running || event.kind == .approval)
            ? event.processID.map { directory.appendingPathComponent("active-\(event.agent.rawValue)-\($0).json") }
            : nil
        guard try EventMailbox.makeRoom(in: directory, for: marker) else { return false }

        let now = Date().timeIntervalSince1970
        object["occurred_at"] = now
        if let pid = event.processID {
            let birth = ProcessIdentity.startIdentifier(processID: pid)
            if let birth { object["process_start_usec"] = birth }
            if let owner = ProcessIdentity.ownerBundleID(processID: pid) { object["owner_bundle_id"] = owner }
            if event.isLifecycleSignal {
                guard let birth else { return false }
                let stateURL = directory.appendingPathComponent("active-\(event.agent.rawValue)-\(pid).json")
                let previous = (try? EventMailbox.read(stateURL)).flatMap {
                    try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
                }
                let sameProcess = (previous?["process_start_usec"] as? NSNumber)?.uint64Value == birth
                if event.type == "codexwave-session-shutdown", !sameProcess { return false }
                object["started_at"] = sameProcess ? previous?["started_at"] ?? now : now
                let payload = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
                if event.kind == .running || event.kind == .approval {
                    try writePrivate(payload, to: stateURL)
                } else if fm.fileExists(atPath: stateURL.path) {
                    try fm.removeItem(at: stateURL)
                }
            }
        }
        let payload = try JSONSerialization.data(withJSONObject: object, options: .sortedKeys)
        let name = CodexNotifyHook.makePayloadFileName()
        try writePrivate(payload, to: directory.appendingPathComponent(name))
        if directory == CodexNotifyHook.applicationSupportDirectory {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name(CodexNotifyHook.pingName), object: name, userInfo: nil, deliverImmediately: true)
        }
        return true
    }

    private static func writePrivate(_ data: Data, to url: URL) throws {
        guard data.count <= EventMailbox.maximumEventBytes else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
