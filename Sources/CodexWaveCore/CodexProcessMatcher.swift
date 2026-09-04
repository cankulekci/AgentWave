import Foundation

public enum CodexProcessMatcher {
    public static func matches(path: String, arguments: [String]) -> Bool {
        AgentProcessMatcher.matches(path: path, arguments: arguments, enabled: Set(WatchedAgent.allCases))
    }
}
