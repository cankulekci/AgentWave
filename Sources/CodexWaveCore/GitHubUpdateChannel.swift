import Foundation

public enum GitHubUpdateChannel {
    public static let repository = "cankulekci/CodexWave"
    public static let feedURL = URL(string: "https://raw.githubusercontent.com/cankulekci/CodexWave/updates/appcast.xml")!
    public static let repositoryURL = URL(string: "https://api.github.com/repos/cankulekci/CodexWave")!
    public static let checkInterval: TimeInterval = 86_400

    public static func acceptsCredential(for url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https",
              parts.port == nil || parts.port == 443,
              parts.user == nil, parts.password == nil, parts.fragment == nil else { return false }
        let path = parts.percentEncodedPath
        if parts.host?.lowercased() == "raw.githubusercontent.com" {
            return path == "/\(repository)/updates/appcast.xml" && parts.query == nil
        }
        guard parts.host?.lowercased() == "api.github.com" else { return false }
        let root = "/repos/\(repository)"
        if path == root { return parts.query == nil }
        let prefix = root + "/releases/assets/"
        guard path.hasPrefix(prefix), parts.query == nil else { return false }
        let identifier = path.dropFirst(prefix.count)
        return !identifier.isEmpty && identifier.allSatisfy { $0.isASCII && $0.isNumber }
    }

    public static func validateToken(_ token: String) throws {
        guard (20...1024).contains(token.utf8.count),
              token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw GitHubUpdateError.invalidToken
        }
    }

    public static func headers(for url: URL, token: String) throws -> [String: String] {
        guard acceptsCredential(for: url) else { throw GitHubUpdateError.untrustedAddress }
        try validateToken(token)
        let accept = url.host == "raw.githubusercontent.com" ? "application/rss+xml"
            : url.path.contains("/releases/assets/") ? "application/octet-stream" : "application/vnd.github+json"
        return ["Authorization": "Bearer \(token)", "Accept": accept,
                "X-GitHub-Api-Version": "2022-11-28", "User-Agent": "CodexWave-Updater"]
    }

    public static func checkIsDue(now: Date, lastAttempt: Date?) -> Bool {
        guard let lastAttempt else { return true }
        let elapsed = now.timeIntervalSince(lastAttempt)
        return elapsed >= checkInterval || elapsed < 0
    }

    public static func validateResponse(statusCode: Int) throws {
        switch statusCode {
        case 200: return
        case 401: throw GitHubUpdateError.invalidToken
        case 403: throw GitHubUpdateError.accessDenied
        case 404: throw GitHubUpdateError.repositoryUnavailable
        case 429: throw GitHubUpdateError.rateLimited
        default: throw GitHubUpdateError.network
        }
    }
}

public enum GitHubUpdateError: LocalizedError {
    case invalidToken, accessDenied, repositoryUnavailable, rateLimited, network
    case untrustedAddress, missingCLI, signedOut, keychain, timedOut

    public var errorDescription: String? {
        switch self {
        case .invalidToken: return "The GitHub token is invalid or has expired."
        case .accessDenied: return "GitHub denied access. Check repository permissions or try again later."
        case .repositoryUnavailable: return "This GitHub account cannot access the private CodexWave repository."
        case .rateLimited: return "GitHub's request limit was reached. Try again later."
        case .network: return "Could not reach GitHub. Check your connection and try again."
        case .untrustedAddress: return "The update address is outside the CodexWave repository."
        case .missingCLI: return "Install GitHub CLI and sign in, or save a repository access token below."
        case .signedOut: return "Sign in with gh auth login, or save a repository access token below."
        case .keychain: return "The saved GitHub token could not be accessed in Keychain."
        case .timedOut: return "GitHub CLI did not respond. Check your sign-in and try again."
        }
    }
}
