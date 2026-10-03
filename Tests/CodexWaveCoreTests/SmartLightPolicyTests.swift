import XCTest
import CodexWaveCore

final class SmartLightPolicyTests: XCTestCase {
    func testDisabledFilterAllowsLightUnlessMacOSSuppressesIt() {
        XCTAssertTrue(SmartLightPolicy.shouldPlay(enabled: false, lux: 9999, threshold: 150))
        XCTAssertTrue(SmartLightPolicy.shouldPlay(enabled: false, lux: -1, threshold: 150))
        XCTAssertFalse(SmartLightPolicy.shouldPlay(enabled: false, lux: 0, threshold: 150, systemSuppressed: true))
    }

    func testUnavailableOrInvalidReadingsPauseProtectedLight() {
        for reading: Float in [-1, -0.5, .nan, .infinity, -.infinity] {
            XCTAssertFalse(SmartLightPolicy.shouldPlay(enabled: true, lux: reading, threshold: 150))
        }
        for threshold: Float in [0, -1, .nan, .infinity] {
            XCTAssertFalse(SmartLightPolicy.shouldPlay(enabled: true, lux: 0, threshold: threshold))
        }
    }

    func testDarkToBrightToDarkTransition() {
        let readings: [Float] = [0, 149, 150, 1000, 150, 149]
        XCTAssertEqual(readings.map {
            SmartLightPolicy.shouldPlay(enabled: true, lux: $0, threshold: SmartLightPolicy.defaultThreshold)
        }, [true, true, false, false, false, true])
    }

    func testCustomThresholdAndSystemSuppression() {
        XCTAssertTrue(SmartLightPolicy.shouldPlay(enabled: true, lux: 599, threshold: 600))
        XCTAssertFalse(SmartLightPolicy.shouldPlay(enabled: true, lux: 600, threshold: 600))
        XCTAssertFalse(SmartLightPolicy.shouldPlay(enabled: true, lux: 0, threshold: 600, systemSuppressed: true))
    }
}
