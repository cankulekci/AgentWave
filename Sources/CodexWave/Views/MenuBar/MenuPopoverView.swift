import AppKit
import SwiftUI
import CodexWaveCore

struct MenuPopoverView: View {
    @Environment(\.openSettings) private var openSettings
    @ObservedObject private var state: AppState
    @ObservedObject private var updates: UpdateManager

    init(state: AppState, updates: UpdateManager) {
        self.state = state
        self.updates = updates
    }

    private var menuHeight: CGFloat {
        min(560, max(240, (NSScreen.main?.visibleFrame.height ?? 700) - 48))
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                content.fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxHeight: .infinity)
            Divider()
            HStack {
                Button("Settings…") {
                    NSApp.activate(ignoringOtherApps: true)
                    openSettings()
                }
                    .keyboardShortcut(",")
                Spacer()
                Button("Quit CodexWave") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .controlSize(.small)
            .padding(14)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 360, height: menuHeight)
        .codexWaveAppearance()
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: state.isWatching ? "waveform" : "pause.circle")
                    .font(.title2)
                    .foregroundStyle(AppAppearance.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Monitoring")
                        .font(.caption)
                        .foregroundStyle(AppAppearance.secondaryText)
                    Text(state.isWatching ? state.statusMessage : "Paused")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            activity
            Divider()
            keyboardControls

            Button(state.isWatching ? "Pause Monitoring" : "Resume Monitoring") {
                state.toggleWatching()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])

            DisclosureGroup("Last signal details") {
                Text(state.lastDeliveryNote)
                    .font(.callout)
                    .foregroundStyle(AppAppearance.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.top, 6)
            }

            Button("Check for Updates…") { updates.check() }
                .disabled(!updates.canCheck)
                .controlSize(.small)
        }
        .padding(16)
    }

    @ViewBuilder
    private var activity: some View {
        let approvals = state.sessions.filter { $0.kind == .approval }
        let running = state.sessions.filter { $0.kind != .approval }

        if !approvals.isEmpty {
            sessionSection("Needs approval", sessions: approvals)
        }
        if !running.isEmpty {
            sessionSection("Running", sessions: running)
        }
        if !state.recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Recent signals")
                ForEach(state.recent.prefix(3)) { record in
                    CompletionRow(record: record, compact: true)
                }
            }
        }
        if state.sessions.isEmpty, state.recent.isEmpty {
            Text(state.isWatching
                 ? "No activity yet. Start a task in a watched agent, or check its integration in Settings."
                 : "Resume monitoring to receive signals from your agents.")
                .font(.callout)
                .foregroundStyle(AppAppearance.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sessionSection(_ title: String, sessions: [ActivitySession]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(title)
            ForEach(sessions) { session in
                SessionRow(session: session) { state.acknowledgeApproval(session.id) }
            }
        }
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var keyboardControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Keyboard signal")
            if !state.backlight.isAvailable {
                Label("Keyboard light is unavailable on this device. Sound and haptics use their own settings.",
                      systemImage: "keyboard")
                    .font(.callout)
                    .foregroundStyle(AppAppearance.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let warning = state.ambientLightWarning {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(AppAppearance.warning)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Picker("Pattern", selection: $state.selectedPattern) {
                ForEach(AnimationPattern.allCases) { pattern in
                    Text(pattern.displayName).tag(pattern)
                }
            }
            HStack(spacing: 8) {
                Text("Intensity").foregroundStyle(AppAppearance.secondaryText)
                Slider(value: $state.intensity,
                       in: IntensitySetting.minimum...IntensitySetting.maximum, step: 0.05)
                    .accessibilityLabel("Keyboard intensity")
                    .accessibilityValue("\(Int((state.intensity * 100).rounded())) percent")
                Text("\(Int((state.intensity * 100).rounded()))%")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(AppAppearance.secondaryText)
                    .fixedSize()
            }
            Button("Test Keyboard Signal") { state.testAnimation() }
                .keyboardShortcut(.space, modifiers: [.command, .shift])
                .help("Uses your signal settings and respects ambient-light protection, macOS suppression, and Focus.")
        }
    }
}

private struct SessionRow: View {
    let session: ActivitySession
    let acknowledge: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: SignalVisuals.symbol(for: session.kind))
                .foregroundStyle(SignalVisuals.color(for: session.kind))
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(.callout.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Text(session.kind.title)
                    Spacer(minLength: 4)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(session.elapsed(at: context.date)).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(AppAppearance.secondaryText)
                if session.kind == .approval {
                    if session.reminderAcknowledged {
                        Text("Reminders muted")
                            .font(.caption)
                            .foregroundStyle(AppAppearance.secondaryText)
                    } else {
                        Button("Mute Reminders", action: acknowledge).controlSize(.small)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}
