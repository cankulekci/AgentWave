import Foundation

public enum SignalPattern: String, Codable, CaseIterable, Identifiable, Sendable {
    case singlePulse = "Single Pulse"
    case severalPulses = "Several Short Pulses"
    case wave = "Custom Pattern"
    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .singlePulse: return "Single Pulse"
        case .severalPulses: return "Triple Pulse"
        case .wave: return "Wave"
        }
    }
}

public struct SignalProfile: Codable, Equatable, Sendable {
    public var pattern: SignalPattern
    public var light: Bool
    public var sound: Bool
    public var hapticDuration: Double
    public var intensity: Float

    public init(pattern: SignalPattern = .wave, light: Bool = true, sound: Bool = false,
                hapticDuration: Double = 3, intensity: Float = 1) {
        self.pattern = pattern
        self.light = light
        self.sound = sound
        self.hapticDuration = hapticDuration
        self.intensity = intensity
    }

    public static func key(integration: IntegrationID, kind: SignalKind) -> String {
        "\(integration.rawValue).\(kind == .ended ? SignalKind.success.rawValue : kind.rawValue)"
    }

    public static func key(agent: WatchedAgent, kind: SignalKind) -> String {
        key(integration: agent.integration, kind: kind)
    }
}

public struct DeliveryDecision: Equatable, Sendable {
    public var light: Bool
    public var sound: Bool
    public var haptic: Bool
    public var reasons: [String]

    public static func evaluate(profile: SignalProfile, kind: SignalKind, hardwareAvailable: Bool,
                                brightRoom: Bool, focus: Bool, foreground: Bool) -> Self {
        var reasons: [String] = []
        if !hardwareAvailable { reasons.append("Keyboard backlight unavailable.") }
        if !profile.light { reasons.append("Keyboard signal disabled in this profile.") }
        if brightRoom { reasons.append("Keyboard signal skipped: ambient-light protection or macOS suppression is active.") }
        if focus { reasons.append("Focus silenced sound and haptics; light intensity reduced.") }
        if foreground && !kind.isAttention { reasons.append("Sound silenced: the owning app is in front.") }
        return Self(
            light: profile.light && hardwareAvailable && !brightRoom,
            sound: profile.sound && !focus && (!foreground || kind.isAttention),
            haptic: profile.hapticDuration > 0 && !focus,
            reasons: reasons
        )
    }
}
