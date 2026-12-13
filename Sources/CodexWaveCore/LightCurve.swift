import Foundation

/// Keyboard-light effects as pure functions of time, in perceived brightness
/// (0…1). The engine samples them and converts to the backlight value.
///
/// Every effect starts from the level the keyboard is at right now and ends at
/// the level it should return to, so chained or interrupted effects never jump.
public enum LightCurve {
    /// The dimmest level that still reads as "on" between pulses.
    public static let darkFloor: Float = 0.015
    public static let gamma: Float = 2.2
    /// A dip before a pulse only when the keyboard is already this bright; otherwise the rise alone is visible.
    public static let dipThreshold: Float = 0.28

    public static func pwm(fromPerceived perceived: Float) -> Float {
        pow(min(1, max(0, perceived)), gamma)
    }

    public static func perceived(fromPWM pwm: Float) -> Float {
        pow(min(1, max(0, pwm)), 1 / gamma)
    }

    public static func peak(intensity: Float) -> Float {
        darkFloor + (1 - darkFloor) * IntensitySetting.clamp(intensity)
    }

    public enum Easing: Sendable {
        case inOutSine, outSine, outCubic, linear

        func apply(_ t: Double) -> Double {
            let t = min(1, max(0, t))
            switch self {
            case .inOutSine: return -(cos(.pi * t) - 1) / 2
            case .outSine: return sin(t * .pi / 2)
            case .outCubic: return 1 - pow(1 - t, 3)
            case .linear: return t
            }
        }
    }

    /// One piece of an effect: either an eased move to `target`, or a custom shape.
    public enum Segment: Sendable {
        case move(to: Float, duration: TimeInterval, easing: Easing)
        case hold(TimeInterval)
        /// `shape(u)` with u in 0…1 gives the level; it must start and end at `edges`.
        case shape(duration: TimeInterval, edges: Float, shape: @Sendable (Double) -> Float)

        var duration: TimeInterval {
            switch self {
            case .move(_, let d, _), .shape(let d, _, _): return d
            case .hold(let d): return d
            }
        }
    }

    /// A finite effect.
    public struct Shot: Sendable {
        public let start: Float
        public let segments: [Segment]
        public var duration: TimeInterval { segments.reduce(0) { $0 + $1.duration } }

        public init(start: Float, segments: [Segment]) {
            self.start = start
            self.segments = segments
        }

        public var end: Float { level(at: duration) }

        public func level(at time: TimeInterval) -> Float {
            var from = start
            var elapsed: TimeInterval = 0
            for segment in segments {
                let d = segment.duration
                let local = time - elapsed
                switch segment {
                case .move(let to, _, let easing):
                    if local < d { return from + Float(easing.apply(d > 0 ? local / d : 1)) * (to - from) }
                    from = to
                case .hold:
                    if local < d { return from }
                case .shape(_, let edges, let shape):
                    if local < d { return shape(d > 0 ? local / d : 1) }
                    from = edges
                }
                elapsed += d
            }
            return from
        }
    }

    /// The finite effect for a pattern. `start` is where the light is now,
    /// `base` where it must end, `peak` the brightest point allowed.
    public static func shot(_ pattern: SignalPattern, start: Float, base: Float, peak: Float) -> Shot {
        // A pulse must always be visible: if the light already sits above the
        // peak, the pulse dips and rises back to that level instead of dimming.
        let top = max(peak, base)
        let dip: [Segment] = start > dipThreshold ? [.move(to: darkFloor, duration: 0.30, easing: .inOutSine)] : []
        switch pattern {
        case .singlePulse:
            return Shot(start: start, segments: dip + [
                // outSine: a quick attack without a first-frame flash.
                .move(to: top, duration: 0.26, easing: .outSine),
                .hold(0.34),
                .move(to: base, duration: 1.10, easing: .inOutSine)
            ])
        case .severalPulses:
            var segments = dip
            for index in 0..<3 {
                segments += [.move(to: top, duration: 0.19, easing: .outSine), .hold(0.15),
                             .move(to: darkFloor, duration: 0.50, easing: .inOutSine)]
                if index < 2 { segments.append(.hold(0.18)) }
            }
            segments.append(.move(to: base, duration: 0.70, easing: .inOutSine))
            return Shot(start: start, segments: segments)
        case .wave:
            let floor = darkFloor
            return Shot(start: start, segments: [
                .move(to: floor, duration: 0.35, easing: .inOutSine),
                .shape(duration: 5.0, edges: floor) { u in floor + Float(waveShape(u)) * (top - floor) },
                .move(to: base, duration: 0.85, easing: .inOutSine)
            ])
        }
    }

    /// Two swells with a trailing echo. The echo joins through a smooth maximum,
    /// so brightness never shows a kink where the two curves cross.
    static func waveShape(_ u: Double) -> Double {
        let envelope = Easing.inOutSine.apply(u / 0.10) * Easing.inOutSine.apply((1 - u) / 0.16)
        let phase = u * .pi * 4 - .pi / 2
        let primary = 0.5 + 0.5 * sin(phase)
        let echo = 0.5 + 0.36 * sin(phase - 0.34)
        return smoothMax(primary, echo) * envelope
    }

    static func smoothMax(_ a: Double, _ b: Double, softness: Double = 0.01) -> Double {
        min(1, (a + b + sqrt((a - b) * (a - b) + softness)) / 2 - sqrt(softness) / 2)
    }

    /// Continuous glow while agents run: a slow, seamless breath between a dim
    /// level and `peak`. It eases in from `start` over the first second.
    public static let breathPeriod: TimeInterval = 4.8
    public static let breathBlendIn: TimeInterval = 1.0

    public static func breathing(at time: TimeInterval, start: Float, peak: Float) -> Float {
        let low = darkFloor + 0.12 * (peak - darkFloor)
        let cycle = 0.5 - 0.5 * cos(2 * .pi * time / breathPeriod)
        let breath = low + Float(cycle) * (peak - low)
        guard time < breathBlendIn else { return breath }
        let w = Float(Easing.inOutSine.apply(time / breathBlendIn))
        return start + (breath - start) * w
    }
}
