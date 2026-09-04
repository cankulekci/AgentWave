import SwiftUI
import CodexWaveCore

enum SignalVisuals {
    static func color(for kind: SignalKind?) -> Color {
        switch kind {
        case .success: return .green
        case .ended: return .secondary
        case .failure: return .red
        case .approval: return .orange
        case .skipped: return .yellow
        case .running: return .cyan
        case nil: return .secondary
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
