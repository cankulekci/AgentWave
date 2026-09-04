import AppKit
import SwiftUI
import CodexWaveCore

struct MenuPopoverView: View {
    @ObservedObject private var state: AppState

    init(state: AppState) {
        self.state = state
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(state.statusMessage)
                    .font(.headline)
                    .lineLimit(2)
                Spacer()
            }

            if !state.backlight.isAvailable {
                Text("Keyboard backlight unavailable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Picker("Pattern", selection: $state.selectedPattern) {
                    ForEach(AnimationPattern.allCases) { pattern in
                        Text(pattern.displayName).tag(pattern)
                    }
                }
                .labelsHidden()

                Button("Test") {
                    state.testAnimation()
                }
                .help("Plays the selected pattern now. The ambient light filter is ignored.")
            }

            HStack {
                Text("Intensity")
                    .foregroundStyle(.secondary)
                Slider(
                    value: $state.intensity,
                    in: IntensitySetting.minimum...IntensitySetting.maximum,
                    step: 0.05
                )
                .accessibilityLabel("Intensity")
                .accessibilityValue("\(Int((state.intensity * 100).rounded())) percent")
                Text("\(Int((state.intensity * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 36, alignment: .trailing)
            }

            Button(state.isWatching ? "Pause" : "Resume") {
                state.toggleWatching()
            }
            .controlSize(.small)

            Divider()

            Text("Activity")
                .font(.caption)
                .foregroundStyle(.secondary)

            if state.isAgentRunning {
                ActiveSessionRow(
                    summary: state.activeAgentSummary,
                    elapsedText: state.elapsedText
                )
            }

            if state.recent.isEmpty, !state.isAgentRunning {
                Text("None yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.recent.prefix(state.isAgentRunning ? 2 : 3)) { record in
                    CompletionRow(record: record, compact: true)
                }
            }

            Divider()

            HStack {
                if #available(macOS 14.0, *) {
                    SettingsLink {
                        Text("Settings")
                    }
                } else {
                    Button("Settings") {
                        NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                    }
                }
                Spacer()
                Button("Quit") {
                    NSApp.terminate(nil)
                }
            }
            .controlSize(.small)
        }
        .padding(14)
        .frame(width: 320)
    }
}

private struct ActiveSessionRow: View {
    let summary: String
    let elapsedText: String

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: SignalVisuals.symbol(for: .running))
                .foregroundStyle(SignalVisuals.color(for: .running))
                .frame(width: 15)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Running")
                        .font(.caption.weight(.semibold))
                    Text("Live")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Text(elapsedText.isEmpty ? "Now" : elapsedText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                Text(summary)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
