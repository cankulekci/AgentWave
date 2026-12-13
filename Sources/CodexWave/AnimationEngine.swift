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
        case .cancelled:
            return .singlePulse
        case .approval, .input:
            return .wave
        }
    }
}

/// The last level written to the keyboard, shared with the off-main frame loop.
/// Hardware readback is not used mid-effect: CoreBrightness can report a stale
/// or suppressed value, which would make the next effect start with a jump.
private final class CommandedLevel: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Float = 0
    func get() -> Float { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ new: Float) { lock.lock(); value = new; lock.unlock() }
}

/// Plays keyboard-light effects. Frames are produced off the main thread at
/// 60 Hz from `LightCurve`, so a busy UI never makes the light stutter.
///
/// Control model: the first effect takes manual control of the backlight and
/// remembers the user's level. Further effects continue from wherever the light
/// is. Control returns to macOS only after a short fade back to that level.
@MainActor
final class AnimationEngine {
    nonisolated static let framesPerSecond: Double = 60
    /// How long an interrupted effect waits for a successor before fading home.
    static let interruptGrace: TimeInterval = 0.9
    static let settleDuration: TimeInterval = 0.32

    private let clock = ContinuousClock()
    private let commanded = CommandedLevel()
    private var task: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    private var playGeneration: UInt64 = 0
    /// Perceived level to return to, captured when manual control began.
    private var base: Float?
    private(set) var isAnimating = false
    private(set) var isLooping = false

    weak var controller: KeyboardBacklightController?
    var onPlayFinished: (() -> Void)?
    var mayStartLight: () async -> Bool = { false }

    /// Whether CodexWave currently holds manual control of the backlight.
    var hasControl: Bool { base != nil }

    // MARK: Public API

    func playLoopingWave(intensity: Float) {
        play(.wave, intensity: intensity, looping: true)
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
        settleTask?.cancel()
        settleTask = nil
        isAnimating = true
        isLooping = looping
        let peak = LightCurve.peak(intensity: intensity)

        if hapticDuration > 0 {
            TrackpadHaptics.shared.play(duration: hapticDuration, interval: hapticInterval)
        } else {
            TrackpadHaptics.shared.stop()
        }

        task = Task { [weak self] in
            guard let self else { return }
            guard let controller = self.controller else {
                if gen == self.playGeneration { self.markIdle() }
                return
            }
            let allowed = await self.mayStartLight()
            guard gen == self.playGeneration, !Task.isCancelled else { return }
            guard allowed else {
                // Protection blocked the light: fade out anything we own, touch nothing otherwise.
                self.markIdle()
                if self.hasControl { self.settle(turnOff: true, after: 0) }
                return
            }
            let base = self.takeControl(controller)
            let start = self.commanded.get()
            let finished: Bool
            if looping {
                finished = await self.runFrames(controller: controller) { time in
                    LightCurve.breathing(at: time, start: start, peak: peak)
                }
            } else {
                let shot = LightCurve.shot(pattern, start: start, base: base, peak: peak)
                finished = await self.runFrames(controller: controller, duration: shot.duration) { time in
                    shot.level(at: time)
                }
            }
            guard gen == self.playGeneration else { return }
            if finished {
                self.releaseControl(turnOff: false)
                self.markIdle()
                self.onPlayFinished?()
            }
        }
    }

    /// Stops the current effect but keeps the light where it is, so a
    /// higher-priority signal can continue from this level. If nothing follows
    /// shortly, the light fades back on its own.
    func interrupt() {
        playGeneration &+= 1
        task?.cancel()
        task = nil
        markIdle()
        TrackpadHaptics.shared.stop()
        if hasControl { settle(turnOff: false, after: Self.interruptGrace) }
    }

    /// Stops everything and hands the light back to macOS after a short fade.
    /// `turnOff` fades to dark instead (bright room or macOS suppression).
    func cancel(turnOff: Bool = false, stopHaptics: Bool = true) {
        playGeneration &+= 1
        task?.cancel()
        task = nil
        markIdle()
        if stopHaptics { TrackpadHaptics.shared.stop() }
        if hasControl {
            settle(turnOff: turnOff, after: 0)
        } else if turnOff {
            controller?.endAnimation(turnOff: true)
        }
    }

    // MARK: Control

    private func takeControl(_ controller: KeyboardBacklightController) -> Float {
        if let base { return base }
        let originalPWM = controller.beginAnimation()
        let perceived = LightCurve.perceived(fromPWM: originalPWM)
        base = perceived
        commanded.set(perceived)
        return perceived
    }

    private func releaseControl(turnOff: Bool) {
        guard hasControl else { return }
        base = nil
        controller?.endAnimation(turnOff: turnOff)
    }

    private func markIdle() {
        isAnimating = false
        isLooping = false
    }

    /// Fades from the current level to the remembered one (or dark), then ends manual control.
    private func settle(turnOff: Bool, after delay: TimeInterval) {
        settleTask?.cancel()
        let gen = playGeneration
        guard let controller, let base else { return }
        let start = commanded.get()
        let target: Float = turnOff ? 0 : base
        settleTask = Task { [weak self] in
            guard let self else { return }
            if delay > 0 {
                try? await self.clock.sleep(for: .seconds(delay))
                guard !Task.isCancelled, gen == self.playGeneration else { return }
            }
            let shot = LightCurve.Shot(start: start, segments: [
                .move(to: target, duration: Self.settleDuration, easing: .inOutSine)
            ])
            let finished = await self.runFrames(controller: controller, duration: shot.duration) { shot.level(at: $0) }
            guard finished, gen == self.playGeneration else { return }
            self.releaseControl(turnOff: turnOff)
        }
    }

    // MARK: Frames

    /// Samples `level` at 60 Hz off the main actor. Returns false when cancelled.
    private func runFrames(controller: KeyboardBacklightController, duration: TimeInterval? = nil,
                           level: @escaping @Sendable (TimeInterval) -> Float) async -> Bool {
        let commanded = self.commanded
        let clock = self.clock
        let frames = Task.detached(priority: .userInitiated) { () -> Bool in
            let start = clock.now
            var frame = 0
            while !Task.isCancelled {
                let elapsed = Double(frame) / Self.framesPerSecond
                let time = duration.map { min(elapsed, $0) } ?? elapsed
                let perceived = level(time)
                commanded.set(perceived)
                controller.setBrightness(LightCurve.pwm(fromPerceived: perceived))
                if let duration, elapsed >= duration { return true }
                frame += 1
                do {
                    try await clock.sleep(until: start + .seconds(Double(frame) / Self.framesPerSecond))
                } catch {
                    return false
                }
            }
            return false
        }
        return await withTaskCancellationHandler {
            await frames.value
        } onCancel: {
            frames.cancel()
        }
    }
}
