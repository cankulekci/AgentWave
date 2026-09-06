import AppKit
import SwiftUI
import CodexWaveCore

struct MenuPopoverView: View {
    @ObservedObject private var state: AppState
    @ObservedObject private var updates: UpdateManager

    init(state: AppState, updates: UpdateManager) {
        self.state = state
        self.updates = updates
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

            if !state.sessions.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(state.sessions) { session in
                            SessionRow(session: session) { state.acknowledgeApproval(session.id) }
                        }
                    }
                }
                .frame(maxHeight: min(230, CGFloat(state.sessions.count) * 70))
            }

            if state.recent.isEmpty, !state.isAgentRunning {
                Text("None yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(state.recent.prefix(3)) { record in
                    CompletionRow(record: record, compact: true)
                }
            }

            DisclosureGroup("Last signal details") {
                Text(state.lastDeliveryNote)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.caption)

            Button("Check for Updates…") { updates.check() }
                .disabled(!updates.canCheck || updates.isConnecting)
                .controlSize(.small)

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
        .frame(width: 350)
    }
}

private struct SessionRow: View {
    let session: ActivitySession
    let acknowledge: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: SignalVisuals.symbol(for: session.kind))
                .foregroundStyle(SignalVisuals.color(for: session.kind))
                .frame(width: 15)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(session.title).font(.caption.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(session.elapsed(at: context.date))
                            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Text(session.kind.title).font(.caption2).foregroundStyle(.secondary)
                    if session.kind != .approval {
                        Text(session.startedAt, style: .time).font(.caption2).foregroundStyle(.tertiary)
                    }
                    if session.kind == .approval {
                        Spacer()
                        Button(session.reminderAcknowledged ? "Muted" : "Mute reminders", action: acknowledge)
                            .font(.caption2).buttonStyle(.link).disabled(session.reminderAcknowledged)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
