import SwiftUI
import CodexWaveCore

enum SignalVisuals {
    static func color(for kind: SignalKind?) -> Color {
        switch kind {
        case .success: return AppAppearance.success
        case .ended, .skipped, nil: return AppAppearance.secondaryText
        case .failure: return AppAppearance.failure
        case .approval: return AppAppearance.warning
        case .running: return AppAppearance.accent
        }
    }

    static func symbol(for kind: SignalKind?) -> String {
        switch kind {
        case .success: return "checkmark.circle.fill"
        case .ended: return "stop.circle.fill"
        case .failure: return "xmark.circle.fill"
        case .approval: return "exclamationmark.triangle.fill"
        case .skipped: return "eye.slash.fill"
        case .running: return "waveform"
        case nil: return "keyboard"
        }
    }
}
