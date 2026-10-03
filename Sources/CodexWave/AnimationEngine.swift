import Foundation
import CodexWaveCore

typealias AnimationPattern = SignalPattern

extension SignalPattern {
    var symbolName: String {
        switch self {
        case .singlePulse: return "circle.dotted"
        case .severalPulses: return "ellipsis"
        case .wave: return "waveform.path.ecg"
        }
    }

    static func forSignal(_ kind: SignalKind, user: AnimationPattern) -> AnimationPattern {
        switch kind {
        case .success, .ended, .skipped, .running:
            return user
        case .failure:
            return .severalPulses
        case .approval:
            return .wave
        }
    }
}

@MainActor
final class AnimationEngine {
    private static let framesPerSecond: Double = 30
    private static let darkFloor: Float = 0.015
    private static let restoreDuration: TimeInterval = 0.85
    private static let gamma: Float = 2.2

    private let clock = ContinuousClock()
    private var task: Task<Void, Never>?
    private var playGeneration: UInt64 = 0
    private var intensity: Float = 1
    private(set) var isAnimating = false
    private(set) var isLooping = false

    weak var controller: KeyboardBacklightController?
    var onPlayFinished: (() -> Void)?
    var mayStartLight: () async -> Bool = { false }

    private var peak: Float {
        let floor = Self.darkFloor
        return floor + (1 - floor) * IntensitySetting.clamp(intensity)
    }

    func cancel(turnOff: Bool = false, stopHaptics: Bool = true) {
        playGeneration &+= 1
        task?.cancel()
        task = nil
        isAnimating = false
        isLooping = false
        if stopHaptics { TrackpadHaptics.shared.stop() }
        controller?.endAnimation(turnOff: turnOff)
    }

    func playLoopingWave(intensity: Float) {
        play(
            .wave,
            hapticDuration: 0,
            hapticInterval: 0.07,
            intensity: intensity,
            looping: true
        )
    }

    func play(
        _ pattern: AnimationPattern,
        hapticDuration: TimeInterval = 0,
        hapticInterval: TimeInterval = 0.07,
        intensity: Float = 1,
        looping: Bool = false
    ) {
        playGeneration &+= 1
        let gen = playGeneration
        task?.cancel()
        task = nil
        isAnimating = true
        isLooping = looping
        self.intensity = IntensitySetting.clamp(intensity)

        if hapticDuration > 0 {
            TrackpadHaptics.shared.play(duration: hapticDuration, interval: hapticInterval)
        } else {
            TrackpadHaptics.shared.stop()
        }

        task = Task { [weak self] in
            guard let self = self else { return }
            guard let controller = self.controller else {
                if gen == self.playGeneration {
                    self.isAnimating = false
                    self.isLooping = false
                }
                return
            }
            let allowed = await self.mayStartLight()
            guard gen == self.playGeneration, !Task.isCancelled else { return }
            guard allowed else {
                controller.endAnimation(turnOff: true)
                self.isAnimating = false
                self.isLooping = false
                return
            }
            let base = controller.beginAnimation()
            do {
                if looping {
                    while gen == self.playGeneration {
                        try await self.wave(duration: 8.0)
                    }
                } else {
                    try await self.runAnimation(pattern: pattern, basePWM: base)
                    if gen == self.playGeneration {
                        controller.endAnimation()
                        self.isAnimating = false
                        self.isLooping = false
                        self.onPlayFinished?()
                    }
                }
            } catch is CancellationError {
                if gen == self.playGeneration {
                    controller.endAnimation()
                    self.isAnimating = false
                    self.isLooping = false
                }
            } catch {
                if gen == self.playGeneration {
                    controller.endAnimation()
                    self.isAnimating = false
                    self.isLooping = false
                }
            }
        }
    }

    private func runAnimation(pattern: AnimationPattern, basePWM: Float) async throws {
        let base = perceived(fromPWM: basePWM)

        switch pattern {
        case .singlePulse:
            try await bloom(
                returnTo: base,
                rise: 0.22,
                peakHold: 0.38,
                fall: 0.95
            )
        case .severalPulses:
            for i in 0..<3 {
                try Task.checkCancellation()
                try await bloom(
                    returnTo: Self.darkFloor,
                    prep: i == 0,
                    rise: 0.16,
                    peakHold: 0.22,
                    fall: 0.62
                )
                if i < 2 {
                    try await hold(0.20)
                }
            }
        case .wave:
            try await wave(duration: 5.4)
        }

        try await fadePWM(to: basePWM, duration: Self.restoreDuration, easing: Self.easeInOutSine)
    }

    private func bloom(
        returnTo target: Float,
        prep: Bool = true,
        rise: TimeInterval,
        peakHold: TimeInterval,
        fall: TimeInterval
    ) async throws {
        let current = currentPerceived()
        if prep, current > 0.28 {
            try await fadePerceived(to: Self.darkFloor, duration: 0.34, easing: Self.easeInOutSine)
        }
        try await fadePerceived(to: peak, duration: rise, easing: Self.easeOutCubic)
        try await hold(peakHold)
        try await fadePerceived(
            to: min(max(target, Self.darkFloor), peak),
            duration: fall,
            easing: Self.easeInOutSine
        )
    }

    private func wave(duration: TimeInterval) async throws {
        try await fadePerceived(to: Self.darkFloor, duration: 0.38, easing: Self.easeInOutSine)
        let steps = max(1, Int(duration * Self.framesPerSecond))
        let t0 = clock.now
        for i in 0...steps {
            try Task.checkCancellation()
            let t = Double(i) / Double(steps)
            let envelope = Self.easeInOutSine(min(1, t / 0.10))
                * Self.easeInOutSine(min(1, (1 - t) / 0.16))
            let primary = 0.5 + 0.5 * sin(t * .pi * 4.0 - .pi / 2)
            let echo = 0.5 + 0.36 * sin(t * .pi * 4.0 - .pi / 2 - 0.34)
            let mix = Float(max(primary, echo) * envelope)
            let perceived = Self.darkFloor + mix * (peak - Self.darkFloor)
            setPerceived(perceived)
            if i < steps {
                try await clock.sleep(until: t0 + .seconds(duration * Double(i + 1) / Double(steps)))
            }
        }
    }

    private func fadePerceived(to target: Float, duration: TimeInterval, easing: (Double) -> Double) async throws {
        let start = currentPerceived()
        guard abs(start - target) > 0.008 else {
            setPerceived(target)
            return
        }
        try await ramp(from: start, to: target, duration: duration, easing: easing, apply: setPerceived)
    }

    private func fadePWM(to target: Float, duration: TimeInterval, easing: (Double) -> Double) async throws {
        guard let controller else { return }
        let start = controller.getBrightness()
        guard abs(start - target) > 0.008 else {
            controller.setBrightness(target)
            return
        }
        try await ramp(from: start, to: target, duration: duration, easing: easing) { value in
            controller.setBrightness(value)
        }
    }

    private func ramp(
        from start: Float,
        to target: Float,
        duration: TimeInterval,
        easing: (Double) -> Double,
        apply: (Float) -> Void
    ) async throws {
        let steps = max(1, Int(duration * Self.framesPerSecond))
        let t0 = clock.now
        for i in 0...steps {
            try Task.checkCancellation()
            let t = Double(i) / Double(steps)
            let value = start + Float(easing(t)) * (target - start)
            apply(value)
            if i < steps {
                try await clock.sleep(until: t0 + .seconds(duration * Double(i + 1) / Double(steps)))
            }
        }
        apply(target)
    }

    private func hold(_ duration: TimeInterval) async throws {
        guard duration > 0 else { return }
        try await clock.sleep(for: .seconds(duration))
    }

    private func currentPerceived() -> Float {
        perceived(fromPWM: controller?.getBrightness() ?? 0)
    }

    private func setPerceived(_ value: Float) {
        controller?.setBrightness(Self.pwm(fromPerceived: value))
    }

    private func perceived(fromPWM pwm: Float) -> Float {
        let x = max(0, min(1, pwm))
        return pow(x, 1.0 / Self.gamma)
    }

    private static func pwm(fromPerceived perceived: Float) -> Float {
        let x = max(0, min(1, perceived))
        return pow(x, gamma)
    }

    private static func easeInOutSine(_ t: Double) -> Double {
        -(cos(.pi * t) - 1) / 2
    }

    private static func easeOutCubic(_ t: Double) -> Double {
        1 - pow(1 - t, 3)
    }
}
