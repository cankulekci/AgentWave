import Foundation
import Darwin

public enum EventMailbox {
    public static let maximumInputBytes = 1_048_576
    public static let maximumEventBytes = 16_384
    public static let maximumFiles = 256
    public static let maximumScanEntries = 1_024

    public static func readInput(from handle: FileHandle, limit: Int = maximumInputBytes) throws -> Data {
        guard limit >= 0, limit < Int.max else { throw CocoaError(.fileReadTooLarge) }
        var result = Data()
        while result.count <= limit {
            let chunk = try handle.read(upToCount: min(8_192, limit + 1 - result.count)) ?? Data()
            if chunk.isEmpty { return result }
            result.append(chunk)
        }
        throw CocoaError(.fileReadTooLarge)
    }

    public static func read(_ url: URL) throws -> Data {
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_size <= maximumEventBytes else { throw CocoaError(.fileReadTooLarge) }
        // The bounded read also covers growth after fstat.
        return try readInput(from: handle, limit: maximumEventBytes)
    }

    public static func readText(_ url: URL) throws -> String {
        guard let text = String(data: try read(url), encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return text
    }

    public static func files(in directory: URL) throws -> [URL] {
        guard let stream = opendir(directory.path) else { throw CocoaError(.fileReadUnknown) }
        defer { closedir(stream) }
        var result: [URL] = []
        var inspected = 0
        while let entry = readdir(stream) {
            inspected += 1
            guard inspected <= maximumScanEntries else { throw CocoaError(.fileReadTooLarge) }
            if entry.pointee.d_type == DT_DIR { continue }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { String(cString: $0) }
            }
            if isEvent(name) || CodexNotifyHook.isActiveStateFileName(name) {
                result.append(directory.appendingPathComponent(name))
            }
        }
        return result
    }

    public static func isEvent(_ name: String) -> Bool {
        CodexNotifyHook.payloadURL(for: name) != nil || name == CodexNotifyHook.legacyPayloadFileName
    }

    private static func removeIfPresent(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch let error as CocoaError where error.code == .fileNoSuchFile { }
    }

    // Called under the writer lock. Keep live markers; evict the oldest pending signals first.
    static func makeRoom(in directory: URL, for marker: URL?) throws -> Bool {
        let fm = FileManager.default
        var retained: [(URL, Date)] = []
        var activeCount = 0
        for url in try files(in: directory) {
            guard let text = try? readText(url), let event = CodexNotifyEvent.parse(json: text) else {
                try removeIfPresent(url)
                continue
            }
            if isEvent(url.lastPathComponent) {
                let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                let date = event.occurredAt ?? modified
                if Date().timeIntervalSince(date) > 300 { try removeIfPresent(url) }
                else { retained.append((url, date)) }
            } else if let pid = event.processID, let birth = event.processStartIdentifier,
                      ProcessIdentity.startIdentifier(processID: pid) == birth,
                      event.kind == .running || event.kind == .approval {
                activeCount += 1
            } else { try removeIfPresent(url) }
        }
        let slots = 1 + ((marker.map { !fm.fileExists(atPath: $0.path) } ?? false) ? 1 : 0)
        let excess = max(0, activeCount + retained.count + slots - maximumFiles)
        for (url, _) in retained.sorted(by: { $0.1 < $1.1 }).prefix(excess) {
            try removeIfPresent(url)
        }
        return activeCount + max(0, retained.count - excess) + slots <= maximumFiles
    }
}
