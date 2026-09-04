import Foundation

public enum QuietPolicy {
    /// Haptics + sound off when muted or (if enabled) when Focus is on.
    public static func silenceHapticsAndSound(
        muteUntil: Date?,
        now: Date = Date(),
        respectFocus: Bool,
        focusActive: Bool
    ) -> Bool {
        if let muteUntil, now < muteUntil {
            return true
        }
        if respectFocus && focusActive {
            return true
        }
        return false
    }

    public static func isMuted(muteUntil: Date?, now: Date = Date()) -> Bool {
        guard let muteUntil else { return false }
        return now < muteUntil
    }

    /// Lights still play while silenced, but pulled back so a meeting isn't a full blast.
    public static func effectiveIntensity(base: Float, silenced: Bool) -> Float {
        let clamped = min(1, max(0.2, base))
        return silenced ? min(clamped, 0.55) : clamped
    }
}

public enum IntensitySetting {
    public static let `default`: Float = 1.0
    public static let minimum: Float = 0.25
    public static let maximum: Float = 1.0

    public static func clamp(_ value: Float) -> Float {
        min(maximum, max(minimum, value))
    }
}
