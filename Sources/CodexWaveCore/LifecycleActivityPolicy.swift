import Darwin

public enum ProcessIdentity {
    /// Darwin's process birth timestamp is stable for the lifetime of a PID,
    /// so it distinguishes a restarted/reused PID from the Pi process that
    /// created an activity marker.
    public static func startIdentifier(processID: Int32) -> UInt64? {
        guard processID > 0 else { return nil }
        var info = proc_bsdinfo()
        let expectedSize = Int32(MemoryLayout<proc_bsdinfo>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            proc_pidinfo(processID, PROC_PIDTBSDINFO, 0, pointer, expectedSize)
        }
        guard result == expectedSize else { return nil }

        let seconds = UInt64(info.pbi_start_tvsec)
        let microseconds = UInt64(info.pbi_start_tvusec)
        guard seconds <= (UInt64.max - microseconds) / 1_000_000 else { return nil }
        return seconds * 1_000_000 + microseconds
    }
}

public enum LifecycleActivityPolicy {
    /// A lifecycle-backed session remains active only while both pieces of
    /// evidence agree. Requiring the state file lets CodexWave recover when a
    /// settle notification is missed but the interactive CLI stays open.
    public static func shouldRemainActive(
        agent: WatchedAgent,
        processID: Int32,
        processAlive: Bool,
        stateFileExists: Bool,
        expectedProcessStartIdentifier: UInt64?,
        currentProcessStartIdentifier: UInt64?
    ) -> Bool {
        shouldRemainActive(integration: agent.integration, processID: processID, processAlive: processAlive,
                           stateFileExists: stateFileExists, expectedProcessStartIdentifier: expectedProcessStartIdentifier,
                           currentProcessStartIdentifier: currentProcessStartIdentifier)
    }

    public static func shouldRemainActive(
        integration: IntegrationID,
        processID: Int32,
        processAlive: Bool,
        stateFileExists: Bool,
        expectedProcessStartIdentifier: UInt64?,
        currentProcessStartIdentifier: UInt64?
    ) -> Bool {
        processID > 0
            && processAlive
            && stateFileExists
            && expectedProcessStartIdentifier != nil
            && expectedProcessStartIdentifier == currentProcessStartIdentifier
    }
}
