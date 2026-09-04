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

struct SignatureSurface: ViewModifier {
    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            content.glassEffect(
                .regular,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(.separator.opacity(0.7), lineWidth: 0.5)
            }
    }
}

extension View {
    func signatureSurface() -> some View {
        modifier(SignatureSurface())
    }
}
