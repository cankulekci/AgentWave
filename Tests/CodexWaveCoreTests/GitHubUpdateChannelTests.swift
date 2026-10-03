import XCTest
@testable import CodexWaveCore

final class GitHubUpdateChannelTests: XCTestCase {
    func testAutomaticChecksWaitADayAndRecoverFromClockChanges() {
        let now = Date(timeIntervalSince1970: 2_000_000)
        XCTAssertTrue(GitHubUpdateChannel.checkIsDue(now: now, lastAttempt: nil))
        XCTAssertFalse(GitHubUpdateChannel.checkIsDue(now: now, lastAttempt: now.addingTimeInterval(-3600)))
        XCTAssertTrue(GitHubUpdateChannel.checkIsDue(now: now, lastAttempt: now.addingTimeInterval(-86_400)))
        XCTAssertTrue(GitHubUpdateChannel.checkIsDue(now: now, lastAttempt: now.addingTimeInterval(60)))
    }

}
