import Foundation

public enum SmartLightPolicy {
    /// Disabled → play; unknown lux (`< 0`) → play; else play when `lux < threshold`.
    public static func shouldPlay(enabled: Bool, lux: Float, threshold: Float) -> Bool {
        if !enabled {
            return true
        }
        if lux < 0 {
            return true
        }
        return lux < threshold
    }
}
