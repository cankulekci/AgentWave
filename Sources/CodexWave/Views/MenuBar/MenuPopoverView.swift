import AppKit
import SwiftUI
import CodexWaveCore

struct MenuPopoverView: View {
    @ObservedObject private var state: AppState
    @Environment(\.openWindow) private var openWindow

    init(state: AppState) {
        self.state = state
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if !state.backlight.isAvailable {
                Label("Hardware control unavailable — preview only", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            KeyboardSignalPreview(state: state, compact: true)

            controls

            Divider()

            recentActivity

            Divider()

            footer
        }
        .padding(14)
        .frame(width: 360)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("CodexWave")
                    .font(.system(size: 14, weight: .semibold))
                Text(state.statusMessage)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()
            StatusPill(
                title: statusTitle,
                systemImage: statusSymbol,
                color: statusColor
            )
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                Picker("Signal", selection: $state.selectedPattern) {
                    ForEach(AnimationPattern.allCases) { pattern in
                        Label(pattern.displayName, systemImage: pattern.symbolName).tag(pattern)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: .infinity)

                Button {
                    state.testAnimation()
                } label: {
                    Label("Test", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .help("Play the selected signal now. Smart Light is ignored for previews.")
            }

            HStack(spacing: 10) {
                Text("Intensity")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Slider(
                    value: $state.intensity,
                    in: IntensitySetting.minimum...IntensitySetting.maximum,
                    step: 0.05
                ) {
                    Text("Signal intensity")
                }
                .accessibilityValue("\(Int((state.intensity * 100).rounded())) percent")
                Text("\(Int((state.intensity * 100).rounded()))%")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }

            HStack(spacing: 8) {
                Button {
                    state.toggleWatching()
                } label: {
                    Label(state.isWatching ? "Pause" : "Resume",
                          systemImage: state.isWatching ? "pause.fill" : "play.fill")
                }

                Button {
                    state.isMutedNow ? state.clearMute() : state.muteForFifteenMinutes()
                } label: {
                    Label(state.isMutedNow ? "End Quiet" : "Quiet 15 min",
                          systemImage: state.isMutedNow ? "speaker.wave.2" : "speaker.slash")
                }

                Spacer()
            }
            .controlSize(.small)
        }
    }

    private var recentActivity: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("RECENT SIGNALS")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("metadata only")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }

            if state.recent.isEmpty {
                Text("No completion signals yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                ForEach(state.recent.prefix(3)) { record in
                    CompletionRow(record: record, compact: true)
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                openWindow(id: "signal-studio")
                NSApp.activate(ignoringOtherApps: true)
            } label: {
                Label("Open Signal Studio", systemImage: "waveform.path.ecg.rectangle")
            }

            Spacer()

            if #available(macOS 14.0, *) {
                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .help("Settings")
                .accessibilityLabel("Open Settings")
            } else {
                Button {
                    NSApp.sendAction(Selector(("showPreferencesWindow:")), to: nil, from: nil)
                } label: {
                    Image(systemName: "gearshape")
                }
                .help("Settings")
                .accessibilityLabel("Open Settings")
            }

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .help("Quit CodexWave")
            .accessibilityLabel("Quit CodexWave")
        }
        .controlSize(.small)
    }

    private var statusTitle: String {
        if !state.isWatching { return "Paused" }
        if state.isMutedNow { return "Quiet" }
        if state.isCodexRunning { return "Running" }
        if let kind = state.lastKind { return kind.title }
        return "Watching"
    }

    private var statusSymbol: String {
        if !state.isWatching { return "pause.fill" }
        if state.isMutedNow { return "speaker.slash.fill" }
        return SignalVisuals.symbol(for: state.lastKind)
    }

    private var statusColor: Color {
        if !state.isWatching { return .secondary }
        if state.isMutedNow { return .purple }
        return SignalVisuals.color(for: state.lastKind)
    }
}
