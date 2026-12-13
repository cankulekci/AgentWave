import XCTest
@testable import CodexWaveCore

final class LightCurveTests: XCTestCase {
    private let frame = 1.0 / 60

    private func samples(_ shot: LightCurve.Shot) -> [Float] {
        stride(from: 0.0, through: shot.duration + frame, by: frame).map { shot.level(at: $0) }
    }

    /// Largest change between consecutive 60 Hz frames, in perceived brightness.
    private func maxStep(_ values: [Float]) -> Float {
        zip(values, values.dropFirst()).map { abs($1 - $0) }.max() ?? 0
    }

    func testEveryPatternStartsWhereTheLightIsAndEndsAtBase() {
        for pattern in SignalPattern.allCases {
            for (start, base) in [(Float(0.0), Float(0.0)), (0.45, 0.30), (0.9, 0.9), (0.2, 0.6)] {
                let shot = LightCurve.shot(pattern, start: start, base: base, peak: LightCurve.peak(intensity: 0.8))
                XCTAssertEqual(shot.level(at: 0), start, accuracy: 0.0001, "\(pattern) must not jump at the start")
                XCTAssertEqual(shot.end, base, accuracy: 0.0001, "\(pattern) must end at the user's level")
            }
        }
    }

    func testNoVisibleJumpBetweenFrames() {
        // The fastest move is a 0.19 s rise to full brightness; its first frame is the steepest.
        for pattern in SignalPattern.allCases {
            let shot = LightCurve.shot(pattern, start: 0.6, base: 0.6, peak: 1)
            XCTAssertLessThan(maxStep(samples(shot)), 0.15, "\(pattern) has a step a viewer would see as a flash")
        }
    }

    func testPeakRespectsIntensity() {
        let peak = LightCurve.peak(intensity: 0.5)
        for pattern in SignalPattern.allCases {
            let shot = LightCurve.shot(pattern, start: 0, base: 0, peak: peak)
            XCTAssertLessThanOrEqual(samples(shot).max() ?? 0, peak + 0.0001, "\(pattern) exceeds the intensity limit")
            XCTAssertGreaterThan(samples(shot).max() ?? 0, peak * 0.85, "\(pattern) never reaches its peak")
        }
    }

    func testPulseStaysVisibleWhenKeyboardIsAlreadyBrighterThanThePeak() {
        let shot = LightCurve.shot(.singlePulse, start: 0.9, base: 0.9, peak: LightCurve.peak(intensity: 0.3))
        let values = samples(shot)
        XCTAssertLessThan(values.min() ?? 1, 0.1, "a bright keyboard dips first so the pulse is visible")
        XCTAssertEqual(values.last ?? 0, 0.9, accuracy: 0.0001)
        XCTAssertLessThanOrEqual(values.max() ?? 0, 0.9 + 0.0001, "the pulse never overshoots the user's own level")
    }

    func testWaveHasNoKinkWhereSwellAndEchoCross() {
        // Second differences stay small: max() of two sines would spike here.
        let values = stride(from: 0.0, through: 1.0, by: 1.0 / 300).map { LightCurve.waveShape($0) }
        let curvature = zip(zip(values, values.dropFirst()), values.dropFirst(2)).map { abs($0.1 - 2 * $0.0 + $1 - 0) }
        let second = zip(values.indices.dropFirst(), values.indices.dropFirst(2)).map { i, j in abs(values[j] - 2 * values[i] + values[i - 1]) }
        XCTAssertLessThan(second.max() ?? 1, 0.004)
        XCTAssertFalse(curvature.isEmpty)
        XCTAssertEqual(LightCurve.waveShape(0), 0, accuracy: 0.0001)
        XCTAssertEqual(LightCurve.waveShape(1), 0, accuracy: 0.0001)
    }

    func testBreathingLoopIsSeamlessAndEasesInFromTheCurrentLevel() {
        let peak = LightCurve.peak(intensity: 0.6)
        XCTAssertEqual(LightCurve.breathing(at: 0, start: 0.42, peak: peak), 0.42, accuracy: 0.0001)
        let t = LightCurve.breathBlendIn + 0.37
        XCTAssertEqual(LightCurve.breathing(at: t, start: 0.42, peak: peak),
                       LightCurve.breathing(at: t + LightCurve.breathPeriod, start: 0.42, peak: peak), accuracy: 0.0001)
        let values = stride(from: 0.0, through: 3 * LightCurve.breathPeriod, by: frame).map { LightCurve.breathing(at: $0, start: 0.9, peak: peak) }
        XCTAssertLessThan(maxStep(values), 0.02, "a breath never jumps, even when starting above its own range")
        XCTAssertGreaterThan(values.dropFirst(120).min() ?? 0, 0, "the running glow never goes fully dark")
        XCTAssertLessThanOrEqual(values.dropFirst(120).max() ?? 1, peak + 0.0001)
    }

    func testPerceptualMappingRoundTrips() {
        for value in stride(from: Float(0), through: 1, by: 0.1) {
            XCTAssertEqual(LightCurve.perceived(fromPWM: LightCurve.pwm(fromPerceived: value)), value, accuracy: 0.0001)
        }
    }
}
