import Foundation

public enum SmartLightPolicy {
    /// A conservative app default, not a documented Apple hardware threshold.
    public static let defaultThreshold: Float = 150

    public static func shouldPlay(enabled: Bool, lux: Float, threshold: Float,
                                  systemSuppressed: Bool = false) -> Bool {
        // Never override a suppression reported by macOS, including for previews.
        if systemSuppressed { return false }
        if !enabled {
            return true
        }
        guard lux.isFinite, lux >= 0, threshold.isFinite, threshold > 0 else { return false }
        return lux < threshold
    }
}
