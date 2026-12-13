import Foundation
import Darwin

public enum SignalEmitter {
    /// Accepts the schema-1 argument vocabulary (Codex notify, the version-1
    /// Pi extension) and schema-2 objects alike. Only metadata reaches disk.
    @discardableResult
    public static func emit(json: String, directory: URL = CodexNotifyHook.applicationSupportDirectory) throws -> Bool {
        guard json.utf8.count <= EventMailbox.maximumInputBytes,
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        if (object["schema"] as? NSNumber)?.intValue == 2 {
            return try emit(raw: object, directory: directory)
        }
        guard let event = CodexNotifyEvent.parse(object: object) else { return false }
        var raw: [String: Any] = ["schema": 2, "integration": event.integration.rawValue, "state": event.state.rawValue]
        if let pid = event.processID { raw["pid"] = Int(pid) }
        if let project = event.project { raw["project"] = project }
        if event.type.lowercased() == "codexwave-session-shutdown" { raw["shutdown"] = true }
        return try emit(raw: raw, directory: directory)
    }

    /// Writes one schema-2 event. Identifiers are hashed with the mailbox salt;
    /// process identity, owning application, timestamps and sequence numbers are
    /// computed here rather than trusted from the caller.
    @discardableResult
    public static func emit(raw object: [String: Any], directory: URL = CodexNotifyHook.applicationSupportDirectory) throws -> Bool {
        guard let rawIntegration = object["integration"] as? String,
              let integration = IntegrationID(rawValue: rawIntegration.lowercased()),
              let rawState = object["state"] as? String,
              let state = SessionState(rawValue: rawState.lowercased()),
              state != .idle, state != .unknown else { return false }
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

        let salt = try IdentitySalt.load(directory: directory)
        var output: [String: Any] = ["schema": 2, "integration": integration.rawValue, "state": state.rawValue]
        if let engine = (object["engine"] as? String).flatMap({ IntegrationID(rawValue: $0.lowercased()) }) {
            output["engine"] = engine.rawValue
        }
        let rawProject = (object["project"] as? String) ?? (object["cwd"] as? String)
        if let project = rawProject.flatMap(CodexNotifyEvent.sanitizedProjectName) { output["project"] = project }

        let pid = CodexNotifyEvent.parseProcessID(object["pid"])
        var birth: UInt64?
        if let pid {
            guard let current = ProcessIdentity.startIdentifier(processID: pid) else { return false }
            birth = current
            output["pid"] = Int(pid)
            output["process_start_usec"] = current
            if let owner = ProcessIdentity.ownerBundleID(processID: pid) {
                output["owner_bundle_id"] = owner
                if let host = IntegrationID.hostIntegration(forBundleID: owner), host != integration { output["host"] = host.rawValue }
            }
            if output["host"] == nil, let daemon = ProcessIdentity.hostDaemon(processID: pid), daemon != integration {
                output["host"] = daemon.rawValue
            }
        }
        let processIdentity = pid.flatMap { pid in birth.map { SessionKey.processIdentityString(pid: pid, birth: $0) } }
        func hashed(_ key: String, domain: String? = nil, fallback: String? = nil) -> String? {
            let value = rawIdentifier(object[key]) ?? fallback
            return value.map { IdentityHash.hash($0, domain: domain ?? key, salt: salt) }
        }
        let instance = hashed("instance", fallback: processIdentity)
        let session = hashed("session", fallback: processIdentity)
        for (key, value) in [("instance", instance), ("session", session), ("turn", hashed("turn")),
                             ("parent", hashed("parent", domain: "session")), ("request_id", hashed("request_id")),
                             ("engine_session", hashed("engine_session"))] where value != nil {
            output[key] = value
        }
        guard state.isTerminal || (instance != nil && session != nil) else { return false }

        let now = Date().timeIntervalSince1970
        output["occurred_at"] = now
        var marker: URL?
        if let instance, let session {
            let key = SessionKey(integration: integration, instance: instance, session: session)
            let url = MarkerStore.url(for: key, directory: directory)
            let previous = MarkerStore.read(url)
            let sameSession = previous?.session == session
            // A shutdown after the session already settled must not produce a second result.
            if state == .ended, object["shutdown"] as? Bool == true, !sameSession { return false }
            if sameSession, output["parent"] == nil { output["parent"] = previous?.parent }
            output["seq"] = sameSession ? (previous?.sequence ?? 0) + 1 : 1
            output["started_at"] = sameSession ? previous?.startedAt?.timeIntervalSince1970 ?? now : now
            marker = state.isActive ? url : nil
            guard try EventMailbox.makeRoom(in: directory, for: marker) else { return false }
            let payload = try JSONSerialization.data(withJSONObject: output, options: .sortedKeys)
            if state.isActive {
                try writePrivate(payload, to: url)
            } else if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
        } else {
            guard try EventMailbox.makeRoom(in: directory, for: nil) else { return false }
        }
        let payload = try JSONSerialization.data(withJSONObject: output, options: .sortedKeys)
        let name = CodexNotifyHook.makePayloadFileName()
        try writePrivate(payload, to: directory.appendingPathComponent(name))
        if directory == CodexNotifyHook.applicationSupportDirectory {
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name(CodexNotifyHook.pingName), object: name, userInfo: nil, deliverImmediately: true)
        }
        return true
    }

    /// Rewrites schema-1 markers under their schema-2 name. Markers for exited
    /// processes are deleted. Called once per app launch.
    public static func migrateLegacyMarkers(directory: URL = CodexNotifyHook.applicationSupportDirectory) {
        guard let urls = try? EventMailbox.files(in: directory) else { return }
        for url in urls where MarkerStore.isLegacyFileName(url.lastPathComponent) {
            defer { try? FileManager.default.removeItem(at: url) }
            guard let event = MarkerStore.read(url), event.schema == 1, MarkerStore.isLive(event),
                  let pid = event.processID else { continue }
            var raw: [String: Any] = ["schema": 2, "integration": event.integration.rawValue,
                                      "state": event.state.rawValue, "pid": Int(pid)]
            if let project = event.project { raw["project"] = project }
            _ = try? emit(raw: raw, directory: directory)
        }
    }

    private static func rawIdentifier(_ value: Any?) -> String? {
        switch value {
        case let text as String:
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty || trimmed.utf8.count > 512 ? nil : trimmed
        case let number as NSNumber:
            return number.stringValue
        default:
            return nil
        }
    }

    private static func writePrivate(_ data: Data, to url: URL) throws {
        guard data.count <= EventMailbox.maximumEventBytes else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
