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
            monitoringHeader
                .padding(16)
            Divider()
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
            activity
            Divider()
            DisclosureGroup("Keyboard signal") {
                keyboardControls
                    .padding(.top, 8)
            }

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

    private var monitoringHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: state.isWatching ? "waveform" : "pause.circle")
                .font(.title2)
                .foregroundStyle(AppAppearance.accent)
                .accessibilityHidden(true)
            Text(state.isWatching ? state.statusMessage : "Paused")
                .font(.headline)
                .lineLimit(2)
                .help(state.statusMessage)
            Spacer(minLength: 0)
            Button(state.isWatching ? "Pause" : "Resume") { state.toggleWatching() }
                .accessibilityLabel(state.isWatching ? "Pause monitoring" : "Resume monitoring")
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .controlSize(.small)
        }
    }

    @ViewBuilder
    private var activity: some View {
        let visible = MenuSessionVisibility.visibleSessions(in: state.sessions)
        let approvals = visible.filter { $0.state == .waitingApproval }
        let input = visible.filter { $0.state == .waitingInput }
        let running = visible.filter { $0.state == .running || $0.state == .finishing }
        let unknown = visible.filter { $0.state == .unknown }

        if !approvals.isEmpty {
            sessionSection("Needs approval", sessions: approvals)
        }
        if !input.isEmpty {
            sessionSection("Waiting for input", sessions: input)
        }
        if !running.isEmpty {
            sessionSection("Running", sessions: running)
        }
        if !unknown.isEmpty {
            sessionSection("Connection lost", sessions: unknown)
        }
        if !state.recent.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("Recent signals")
                ForEach(state.recent.prefix(3)) { record in
                    CompletionRow(record: record, compact: true)
                }
            }
        }
        if visible.isEmpty, state.recent.isEmpty {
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

enum MenuSessionVisibility {
    static func visibleSessions(in sessions: [ActivitySession]) -> [ActivitySession] {
        let activeKeys = Set(sessions.map(\.key.baseKey))
        return sessions.filter { session in
            guard let parent = session.parent, session.state != .waitingApproval, session.state != .waitingInput else {
                return true
            }
            let parentKey = SessionKey(integration: session.integration, instance: session.key.instance, session: parent)
            return !activeKeys.contains(parentKey.baseKey)
        }
    }
}

private struct SessionRow: View {
    @State private var activationFailed = false
    let session: ActivitySession
    let acknowledge: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: SignalVisuals.symbol(for: session.state))
                .foregroundStyle(SignalVisuals.color(for: session.state))
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(.callout.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                HStack {
                    Text(session.childCount > 0 ? "\(session.state.title) · \(session.childCount) sub-agent\(session.childCount == 1 ? "" : "s")" : session.state.title)
                    Spacer(minLength: 4)
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        Text(session.elapsed(at: context.date)).monospacedDigit()
                    }
                }
                .font(.caption)
                .foregroundStyle(AppAppearance.secondaryText)
                attentionActions
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var attentionActions: some View {
        if session.state == .waitingApproval || session.state == .waitingInput {
            HStack {
                if SessionOrigin.application(for: session) != nil {
                    Button("Show App", action: showApplication)
                        .help("Bring the app running this session to the front")
                        .accessibilityHint("Brings the app running this session to the front")
                }
                if session.state == .waitingApproval {
                    if session.reminderAcknowledged {
                        Text("Reminders muted")
                            .font(.caption)
                            .foregroundStyle(AppAppearance.secondaryText)
                    } else {
                        Button("Mute Reminders", action: acknowledge)
                    }
                }
            }
            .controlSize(.small)
            if activationFailed {
                Text("Couldn’t switch apps.")
                    .font(.caption)
                    .foregroundStyle(AppAppearance.secondaryText)
            }
        }
    }

    private func showApplication() {
        guard let application = SessionOrigin.application(for: session) else {
            activationFailed = true
            return
        }
        NSApp.yieldActivation(to: application)
        activationFailed = !application.activate(from: .current, options: [])
    }
}
