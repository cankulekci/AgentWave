import Foundation

public enum GitHubUpdateChannel {
    public static let feedURL = URL(string: "https://raw.githubusercontent.com/cankulekci/CodexWave/updates/appcast.xml")!
    public static let checkInterval: TimeInterval = 86_400

    public static func checkIsDue(now: Date, lastAttempt: Date?) -> Bool {
        guard let lastAttempt else { return true }
        let elapsed = now.timeIntervalSince(lastAttempt)
        return elapsed >= checkInterval || elapsed < 0
    }
}
