import Foundation
import CodexWaveCore

enum AnimationPattern: String, CaseIterable, Identifiable {
    case breathing = "Breathing"
    case singlePulse = "Single Pulse"
    case severalPulses = "Several Short Pulses"
    case fadeUpStay = "Fade Up & Stay On"
    case customPattern = "Custom Pattern"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .breathing: return "Breathing"
        case .singlePulse: return "Single Pulse"
        case .severalPulses: return "Triple Pulse"
        case .fadeUpStay: return "Fade & Hold · 60s"
        case .customPattern: return "Signature Wave"
        }
    }

    var symbolName: String {
        switch self {
        case .breathing: return "waveform.path"
        case .singlePulse: return "circle.dotted"
        case .severalPulses: return "ellipsis"
        case .fadeUpStay: return "sun.max"
        case .customPattern: return "waveform.path.ecg"
        }
    }

    static func forSignal(_ kind: SignalKind, user: AnimationPattern) -> AnimationPattern {
        switch kind {
        case .success, .ended, .skipped, .running:
            return user
        case .failure:
            return .severalPulses
        case .approval:
            return .fadeUpStay
        }
    }
}

@MainActor
final class AnimationEngine {
    private static let framesPerSecond: Double = 30
    private static let stayOnHold: TimeInterval = 60
    private static let breathFloor: Float = 0.12
    private static let pulseFloor: Float = 0.08
    private static let gamma: Float = 2.2

    private let clock = ContinuousClock()
    private var task: Task<Void, Never>?
    private var playGeneration: UInt64 = 0
    private var intensity: Float = 1
    private(set) var isAnimating = false
    private(set) var isLooping = false

    weak var controller: KeyboardBacklightController?
    var onPlayFinished: (() -> Void)?

    private var peak: Float {
        let floor = Self.breathFloor
        return floor + (1 - floor) * IntensitySetting.clamp(intensity)
    }

    func cancel() {
        playGeneration &+= 1
        task?.cancel()
        task = nil
        isAnimating = false
        isLooping = false
        TrackpadHaptics.shared.stop()
        controller?.endAnimation()
    }

    func playLoopingBreath(intensity: Float) {
        play(
            .breathing,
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

        controller?.beginAnimation()
        let base = controller?.getBrightness() ?? 0

        task = Task { [weak self] in
            guard let self = self else { return }
            guard let controller = self.controller else {
                if gen == self.playGeneration {
                    self.isAnimating = false
                    self.isLooping = false
                }
                return
            }
            do {
                if looping {
                    while gen == self.playGeneration {
                        try await self.breathing(cycles: 1, slow: true)
                    }
                } else {
                    try await self.runAnimation(pattern: pattern, basePWM: base)
                    if gen == self.playGeneration {
                        if pattern == .fadeUpStay {
                            controller.holdManualControl(for: Self.stayOnHold)
                        } else {
                            controller.endAnimation()
                        }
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
        case .breathing:
            try await breathing(cycles: 2, slow: false)
        case .singlePulse:
            try await bloom(returnTo: base)
        case .severalPulses:
            for i in 0..<3 {
                try Task.checkCancellation()
                try await bloom(returnTo: Self.pulseFloor, prep: i == 0)
                if i < 2 {
                    try await hold(0.11)
                }
            }
        case .fadeUpStay:
            try await fadePerceived(to: 0, duration: 0.22, easing: Self.easeInCubic)
            try await hold(0.16)
            try await fadePerceived(to: peak, duration: 1.35, easing: Self.easeOutQuart)
        case .customPattern:
            try await signatureWave()
        }

        if pattern != .fadeUpStay {
            try await fadePWM(to: basePWM, duration: 0.40, easing: Self.easeInOutSine)
        }
    }

    private func bloom(returnTo target: Float, prep: Bool = true) async throws {
        let current = currentPerceived()
        if prep, current > 0.28 {
            try await fadePerceived(to: Self.pulseFloor, duration: 0.18, easing: Self.easeInOutSine)
        }
        try await fadePerceived(to: peak, duration: 0.10, easing: Self.easeOutCubic)
        try await hold(0.06)
        try await fadePerceived(to: min(max(target, Self.pulseFloor), peak), duration: 0.48, easing: Self.easeInOutSine)
    }

    private func breathing(cycles: Int, slow: Bool) async throws {
        let inhale: TimeInterval = slow ? 2.1 : 1.25
        let exhale: TimeInterval = slow ? 2.8 : 1.70
        let peakHold: TimeInterval = slow ? 0.28 : 0.18
        let troughHold: TimeInterval = slow ? 0.45 : 0.22

        for _ in 0..<cycles {
            try Task.checkCancellation()
            try await fadePerceived(to: Self.breathFloor, duration: slow ? 0.35 : 0.22, easing: Self.easeInOutSine)
            try await fadePerceived(to: peak, duration: inhale, easing: Self.easeInOutSine)
            try await hold(peakHold)
            try await fadePerceived(to: Self.breathFloor, duration: exhale, easing: Self.easeInOutSine)
            try await hold(troughHold)
        }
    }

    private func signatureWave() async throws {
        try await fadePerceived(to: Self.breathFloor, duration: 0.16, easing: Self.easeInOutSine)
        let duration: TimeInterval = 2.4
        let steps = max(1, Int(duration * Self.framesPerSecond))
        let t0 = clock.now
        for i in 0...steps {
            try Task.checkCancellation()
            let t = Double(i) / Double(steps)
            let envelope = Self.easeInOutSine(min(1, t / 0.12)) * Self.easeInOutSine(min(1, (1 - t) / 0.18))
            let wave = 0.5 + 0.5 * sin(t * .pi * 2.0)
            let peak2 = 0.5 + 0.32 * sin(t * .pi * 2.0 - 0.15)
            let mix = Float(max(wave, peak2) * envelope)
            let perceived = Self.breathFloor + mix * (peak - Self.breathFloor)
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

    private static func easeInCubic(_ t: Double) -> Double {
        t * t * t
    }

    private static func easeOutQuart(_ t: Double) -> Double {
        1 - pow(1 - t, 4)
    }
}
