import SwiftUI
import CodexWaveCore

struct CompletionRow: View {
    let record: CompletionRecord
    var compact = false

    private static let formatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: SignalVisuals.symbol(for: record.kind))
                .foregroundStyle(SignalVisuals.color(for: record.kind))
                .frame(width: 15)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(record.kind.title)
                        .font((compact ? Font.caption : Font.body).weight(.semibold))
                    Text(sourceTitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(Self.formatter.localizedString(for: record.date, relativeTo: Date()))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }

                Text(record.detail)
                    .font(compact ? .caption2 : .caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 1 : 2)
            }
        }
        .help(record.deliveryNote ?? "")
        .accessibilityElement(children: .combine)
    }

    private var sourceTitle: String {
        switch record.source {
        case .process: return "Run"
        case .notify: return "Hook"
        case .test: return "Test"
        }
    }
}
