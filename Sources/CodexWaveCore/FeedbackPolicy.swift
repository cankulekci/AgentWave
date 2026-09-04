public enum FeedbackPolicy {
    /// Haptics and sound stay quiet while the user has asked CodexWave to
    /// respect an active system Focus.
    public static func silenceHapticsAndSound(
        respectFocus: Bool,
        focusActive: Bool
    ) -> Bool {
        respectFocus && focusActive
    }

    /// Lights still play during Focus, but at a reduced intensity.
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
