import SwiftUI

struct KeyboardSignalPreview: View {
    @ObservedObject private var state: AppState
    @ObservedObject private var backlight: KeyboardBacklightController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let compact: Bool

    init(state: AppState, compact: Bool = false) {
        self.state = state
        self.backlight = state.backlight
        self.compact = compact
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 24, paused: reduceMotion || !state.isCodexRunning)) { timeline in
            Canvas { context, size in
                draw(in: context, size: size, date: timeline.date)
            }
        }
        .aspectRatio(compact ? 2.65 : 2.25, contentMode: .fit)
        .padding(compact ? 10 : 16)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.035, green: 0.045, blue: 0.075),
                            Color(red: 0.06, green: 0.08, blue: 0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 2) {
                Text(state.isCodexRunning ? state.activeAgentSummary.uppercased() : "SIGNAL PREVIEW")
                    .font(.system(size: compact ? 8 : 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.58))
                Text("\(Int((backlight.currentBrightness * 100).rounded()))%")
                    .font(.system(size: compact ? 12 : 15, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
            }
            .padding(compact ? 12 : 18)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.5)
        }
        .shadow(color: Color.cyan.opacity(Double(backlight.currentBrightness) * 0.13), radius: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Keyboard signal preview")
        .accessibilityValue("Brightness \(Int((backlight.currentBrightness * 100).rounded())) percent. \(state.statusMessage)")
    }

    private func draw(in context: GraphicsContext, size: CGSize, date: Date) {
        let brightness = max(0.08, min(1, Double(backlight.currentBrightness)))
        let phase = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 4) / 4
        let deck = CGRect(
            x: size.width * 0.08,
            y: size.height * 0.26,
            width: size.width * 0.84,
            height: size.height * 0.62
        )

        context.fill(
            Path(roundedRect: deck, cornerRadius: size.height * 0.08),
            with: .color(.white.opacity(0.055))
        )
        context.stroke(
            Path(roundedRect: deck, cornerRadius: size.height * 0.08),
            with: .color(.white.opacity(0.14)),
            lineWidth: 0.7
        )

        let columns = compact ? 10 : 12
        let rows = 4
        let gap = max(3, size.width * 0.009)
        let keyWidth = (deck.width - gap * CGFloat(columns + 1)) / CGFloat(columns)
        let keyHeight = (deck.height - gap * CGFloat(rows + 1)) / CGFloat(rows)

        for row in 0..<rows {
            for column in 0..<columns {
                let key = CGRect(
                    x: deck.minX + gap + CGFloat(column) * (keyWidth + gap),
                    y: deck.minY + gap + CGFloat(row) * (keyHeight + gap),
                    width: keyWidth,
                    height: keyHeight
                )
                let waveDistance = abs(Double(column) / Double(max(1, columns - 1)) - phase)
                let sweep = state.isCodexRunning ? max(0, 1 - waveDistance * 5) * 0.16 : 0
                let keyOpacity = 0.08 + brightness * 0.34 + sweep
                context.fill(
                    Path(roundedRect: key, cornerRadius: min(4, keyHeight * 0.23)),
                    with: .color(.white.opacity(keyOpacity))
                )
            }
        }

        var wave = Path()
        let samples = 80
        for sample in 0...samples {
            let t = Double(sample) / Double(samples)
            let x = size.width * (0.12 + 0.76 * t)
            let envelope = sin(.pi * t)
            let y = size.height * 0.18 - CGFloat(sin(t * .pi * 4 + phase * .pi * 2) * envelope) * size.height * 0.06
            sample == 0 ? wave.move(to: CGPoint(x: x, y: y)) : wave.addLine(to: CGPoint(x: x, y: y))
        }
        context.stroke(
            wave,
            with: .linearGradient(
                Gradient(colors: [.cyan.opacity(0.3), .white.opacity(0.9), .purple.opacity(0.45)]),
                startPoint: CGPoint(x: size.width * 0.12, y: 0),
                endPoint: CGPoint(x: size.width * 0.88, y: 0)
            ),
            lineWidth: compact ? 1.1 : 1.5
        )
    }
}
