import AppKit
import CodexWaveCore

@MainActor
enum SessionOrigin {
    static func application(for session: ActivitySession) -> NSRunningApplication? {
        guard session.state.isActive else { return nil }
        if let pid = session.processID {
            guard let birth = session.processStartIdentifier,
                  ProcessIdentity.startIdentifier(processID: pid) == birth else { return nil }
            return ([pid] + ProcessIdentity.ancestors(processID: pid))
                .lazy
                .compactMap { NSRunningApplication(processIdentifier: $0) }
                .first { application in
                    isEligible(application)
                        && session.ownerBundleID.map { $0 == application.bundleIdentifier } != false
                }
        }

        // API-backed sessions carry no PID. Only use a known host with a single running instance.
        guard session.source == .host else { return nil }
        let matches = session.governingIntegration.hostBundleIDs
            .flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .filter { isEligible($0) }
        return matches.count == 1 ? matches.first : nil
    }

    private static func isEligible(_ application: NSRunningApplication) -> Bool {
        application.processIdentifier != NSRunningApplication.current.processIdentifier
            && application.activationPolicy == .regular
            && !application.isTerminated
    }
}
