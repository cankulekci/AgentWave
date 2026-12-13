import SwiftUI
import CodexWaveCore

enum SignalVisuals {
    static func color(for kind: SignalKind?) -> Color {
        switch kind {
        case .success: return AppAppearance.success
        case .ended, .skipped, .cancelled, nil: return AppAppearance.secondaryText
        case .failure: return AppAppearance.failure
        case .approval, .input: return AppAppearance.warning
        case .running: return AppAppearance.accent
        }
    }

    static func symbol(for kind: SignalKind?) -> String {
        switch kind {
        case .success: return "checkmark.circle.fill"
        case .ended: return "stop.circle.fill"
        case .failure: return "xmark.circle.fill"
        case .approval: return "exclamationmark.triangle.fill"
        case .input: return "questionmark.bubble.fill"
        case .cancelled: return "minus.circle.fill"
        case .skipped: return "eye.slash.fill"
        case .running: return "waveform"
        case nil: return "keyboard"
        }
    }

    static func color(for state: SessionState) -> Color {
        switch state {
        case .unknown, .idle: return AppAppearance.secondaryText
        case .finishing: return AppAppearance.accent
        default: return color(for: state.signalKind)
        }
    }

    static func symbol(for state: SessionState) -> String {
        switch state {
        case .unknown: return "wifi.slash"
        case .finishing: return "hourglass"
        case .idle: return "pause.circle"
        default: return symbol(for: state.signalKind)
        }
    }
}
