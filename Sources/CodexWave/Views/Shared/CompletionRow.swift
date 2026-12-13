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
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(record.kind.title)
                        .font((compact ? Font.callout : Font.body).weight(.semibold))
                    Text(sourceTitle)
                        .font(.caption)
                        .foregroundStyle(AppAppearance.secondaryText)
                    Spacer(minLength: 4)
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        Text(abs(record.date.timeIntervalSince(context.date)) < 60
                             ? "Now"
                             : Self.formatter.localizedString(for: record.date, relativeTo: context.date))
                            .font(.caption)
                            .foregroundStyle(AppAppearance.secondaryText)
                    }
                }

                Text(record.detail)
                    .font(.callout)
                    .foregroundStyle(AppAppearance.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .help(record.deliveryNote ?? "")
        .accessibilityElement(children: .combine)
    }

    private var sourceTitle: String {
        switch record.source {
        case .process: return "Run"
        case .notify: return "Hook"
        case .host: return "Host"
        case .test: return "Test"
        }
    }
}
