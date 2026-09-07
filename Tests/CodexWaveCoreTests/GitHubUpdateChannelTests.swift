import XCTest
@testable import CodexWaveCore

final class GitHubUpdateChannelTests: XCTestCase {
    func testCredentialsAreRestrictedToExactRepositoryEndpoints() throws {
        let valid = [GitHubUpdateChannel.feedURL.absoluteString, GitHubUpdateChannel.repositoryURL.absoluteString,
                     "https://api.github.com/repos/cankulekci/CodexWave/releases/assets/123"]
        for value in valid { XCTAssertTrue(GitHubUpdateChannel.acceptsCredential(for: try XCTUnwrap(URL(string: value)))) }
        let invalid = [
            "http://api.github.com/repos/cankulekci/CodexWave",
            "https://api.github.com.evil.test/repos/cankulekci/CodexWave",
            "https://api.github.com/repos/other/CodexWave/releases/assets/123",
            "https://api.github.com/repos/cankulekci/CodexWave/releases/assets/123/extra",
            "https://api.github.com/repos/cankulekci/CodexWave/releases/assets/123?redirect=external",
            "https://api.github.com/repos/cankulekci/CodexWave/releases/assets/%31%32%33",
            "https://api.github.com/repos/cankulekci/CodexWave/contents/appcast.xml?ref=main",
            "https://raw.githubusercontent.com/other/CodexWave/updates/appcast.xml",
            "https://raw.githubusercontent.com/cankulekci/CodexWave/main/appcast.xml",
            "https://raw.githubusercontent.com/cankulekci/CodexWave/updates/appcast.xml?token=extra",
            "https://raw.githubusercontent.com.evil.test/cankulekci/CodexWave/updates/appcast.xml",
            "https://raw.githubusercontent.com/cankulekci/CodexWave/updates/%61ppcast.xml",
            "https://user@api.github.com/repos/cankulekci/CodexWave",
            "https://api.github.com:444/repos/cankulekci/CodexWave",
            "https://api.github.com/repos/cankulekci/CodexWave#fragment",
            "https://release-assets.githubusercontent.com/private.zip"
        ]
        for value in invalid { XCTAssertFalse(GitHubUpdateChannel.acceptsCredential(for: try XCTUnwrap(URL(string: value))), value) }
    }

    func testFeedAndAssetRequestsUseTheCorrectMediaType() throws {
        let token = "github_pat_test_only_123456789"
        let feed = try GitHubUpdateChannel.headers(for: GitHubUpdateChannel.feedURL, token: token)
        XCTAssertEqual(feed["Accept"], "application/rss+xml")
        XCTAssertEqual(feed["Authorization"], "Bearer \(token)")
        let asset = try XCTUnwrap(URL(string: "https://api.github.com/repos/cankulekci/CodexWave/releases/assets/123"))
        XCTAssertEqual(try GitHubUpdateChannel.headers(for: asset, token: token)["Accept"], "application/octet-stream")
        XCTAssertThrowsError(try GitHubUpdateChannel.headers(for: URL(string: "https://example.com")!, token: token))
    }

    func testTokensCannotInjectHeaders() {
        for token in ["", "short", "github_pat_123456789\r\nX-Leak: yes", "github_pat_123456789 secret", String(repeating: "a", count: 1025)] {
            XCTAssertThrowsError(try GitHubUpdateChannel.validateToken(token))
        }
    }

    func testAutomaticChecksWaitADayAndRecoverFromClockChanges() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        XCTAssertTrue(GitHubUpdateChannel.checkIsDue(now: now, lastAttempt: nil))
        XCTAssertFalse(GitHubUpdateChannel.checkIsDue(now: now, lastAttempt: now.addingTimeInterval(-3600)))
        XCTAssertTrue(GitHubUpdateChannel.checkIsDue(now: now, lastAttempt: now.addingTimeInterval(-86_400)))
        XCTAssertTrue(GitHubUpdateChannel.checkIsDue(now: now, lastAttempt: now.addingTimeInterval(60)))
    }

    func testAccessFailuresNeverCountAsAValidRepositoryResponse() throws {
        XCTAssertNoThrow(try GitHubUpdateChannel.validateResponse(statusCode: 200))
        for code in [201, 301, 401, 403, 404, 429, 500] { XCTAssertThrowsError(try GitHubUpdateChannel.validateResponse(statusCode: code)) }
    }
}
