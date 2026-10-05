import Foundation
import Darwin

public extension ProcessIdentity {
    static func parentID(processID: Int32) -> Int32? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let count = withUnsafeMutablePointer(to: &info) {
            proc_pidinfo(processID, PROC_PIDTBSDINFO, 0, $0, size)
        }
        guard count == size, info.pbi_ppid > 0 else { return nil }
        return Int32(info.pbi_ppid)
    }

    static func ancestors(processID: Int32) -> [Int32] {
        var result: [Int32] = []
        var current = processID
        while result.count < 64, let parent = parentID(processID: current), parent > 1,
              parent != processID, !result.contains(parent) {
            result.append(parent)
            current = parent
        }
        return result
    }

    /// `e_tdev` is NODEV (all bits set) when the process has no controlling
    /// terminal, which is what `ps` shows as `??` in its TT column. Nil means
    /// the process could not be read.
    static func hasControllingTerminal(processID: Int32) -> Bool? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let count = withUnsafeMutablePointer(to: &info) {
            proc_pidinfo(processID, PROC_PIDTBSDINFO, 0, $0, size)
        }
        guard count == size else { return nil }
        return info.e_tdev != UInt32.max
    }

    static func executablePath(processID: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let count = proc_pidpath(processID, &buffer, UInt32(buffer.count))
        return count > 0 ? String(cString: buffer) : nil
    }

    static func ownerBundleID(processID: Int32) -> String? {
        for pid in [processID] + ancestors(processID: processID) {
            guard let path = executablePath(processID: pid),
                  let range = path.range(of: ".app/") else { continue }
            let appPath = String(path[..<range.lowerBound]) + ".app"
            if let identifier = Bundle(path: appPath)?.bundleIdentifier,
               identifier != "com.codexwave.CodexWave" { return identifier }
        }
        return nil
    }

    static func projectName(processID: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.stride)
        let count = withUnsafeMutablePointer(to: &info) {
            proc_pidinfo(processID, PROC_PIDVNODEPATHINFO, 0, $0, size)
        }
        guard count == size else { return nil }
        return withUnsafePointer(to: &info.pvi_cdir.vip_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: Int(MAXPATHLEN)) {
                CodexNotifyEvent.sanitizedProjectName(String(cString: $0))
            }
        }
    }

    static func claudeAncestor(processID: Int32) -> Int32? {
        // Native Claude installs and the historical node launcher are both supported.
        for pid in ancestors(processID: processID) {
            guard let path = executablePath(processID: pid) else { continue }
            let name = URL(fileURLWithPath: path).lastPathComponent
            if name == "claude" || path.contains("/.local/share/claude/versions/") { return pid }
            if ["node", "bun"].contains(name), arguments(processID: pid).contains(where: {
                $0.contains("@anthropic-ai/claude-code/")
            }) { return pid }
        }
        return nil
    }

    private static func arguments(processID: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, processID]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4, size <= 4_194_304 else { return [] }
        var bytes = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &bytes, &size, nil, 0) == 0 else { return [] }
        let argc = bytes.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0, argc < 65536 else { return [] }
        var index = 4
        while index < size && bytes[index] != 0 { index += 1 }
        while index < size && bytes[index] == 0 { index += 1 }
        var result: [String] = []
        while index < size && result.count < Int(argc) {
            let start = index
            while index < size && bytes[index] != 0 { index += 1 }
            result.append(String(decoding: bytes[start..<index], as: UTF8.self))
            index += 1
        }
        return result
    }
}
