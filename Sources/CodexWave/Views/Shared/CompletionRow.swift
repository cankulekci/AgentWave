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
                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                    Text(sourceTitle)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.quaternary, in: Capsule())
                    Spacer(minLength: 4)
                    Text(Self.formatter.localizedString(for: record.date, relativeTo: Date()))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }

                Text(record.detail)
                    .font(.system(size: compact ? 10 : 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 1 : 2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var sourceTitle: String {
        switch record.source {
        case .process: return "PROCESS"
        case .notify: return "HOOK"
        case .test: return "PREVIEW"
        }
    }
}
