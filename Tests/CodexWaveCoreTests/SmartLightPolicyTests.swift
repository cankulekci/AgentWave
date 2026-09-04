import XCTest
import CodexWaveCore

final class SmartLightPolicyTests: XCTestCase {
    func testDisabledAlwaysPlays() {
        XCTAssertTrue(SmartLightPolicy.shouldPlay(enabled: false, lux: 9999, threshold: 150))
        XCTAssertTrue(SmartLightPolicy.shouldPlay(enabled: false, lux: 0, threshold: 150))
    }

    func testUnknownLuxPlays() {
        XCTAssertTrue(SmartLightPolicy.shouldPlay(enabled: true, lux: -1, threshold: 150))
        XCTAssertTrue(SmartLightPolicy.shouldPlay(enabled: true, lux: -0.5, threshold: 800))
    }

    func testBelowThresholdPlays() {
        XCTAssertTrue(SmartLightPolicy.shouldPlay(enabled: true, lux: 149, threshold: 150))
    }

    func testAtThresholdSkips() {
        XCTAssertFalse(SmartLightPolicy.shouldPlay(enabled: true, lux: 150, threshold: 150))
        XCTAssertFalse(SmartLightPolicy.shouldPlay(enabled: true, lux: 800, threshold: 800))
    }

    func testDaylightVsDefaultSkips() {
        XCTAssertFalse(SmartLightPolicy.shouldPlay(enabled: true, lux: 1000, threshold: 800))
    }
}
