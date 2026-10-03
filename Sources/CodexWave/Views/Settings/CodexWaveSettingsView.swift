import SwiftUI
import ServiceManagement
import CodexWaveCore

struct CodexWaveSettingsView: View {
    @ObservedObject private var state: AppState
    @ObservedObject private var loginItems: LoginItemManager
    @ObservedObject private var updates: UpdateManager
    @State private var selectedPane: SettingsPane = .general
    @State private var profileAgent: WatchedAgent = .pi
    @State private var profileKind: SignalKind = .success

    init(state: AppState, loginItems: LoginItemManager, updates: UpdateManager) {
        self.state = state
        self.loginItems = loginItems
        self.updates = updates
    }

    var body: some View {
        SettingsPaneContainer(selection: $selectedPane) {
            switch selectedPane {
            case .general:
                GeneralSettingsView(state: state, loginItems: loginItems)
            case .signals:
                SignalSettingsView(state: state)
            case .profiles:
                SignalProfilesView(state: state, agent: $profileAgent, kind: $profileKind)
            case .activity:
                ActivitySettingsView(state: state)
            case .agents:
                AgentSettingsView(state: state)
            case .updates:
                UpdatesSettingsView(updates: updates)
            }
        }
        .frame(minWidth: 640, minHeight: 500)
    }
}

private struct GeneralSettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var loginItems: LoginItemManager

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Open CodexWave at login", isOn: loginItemBinding)

                if let message = loginItems.message {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if loginItems.status == .requiresApproval {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                        }
                        Text(message)
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption)
                }

                if loginItems.status == .requiresApproval {
                    Button("Open Login Items") {
                        loginItems.openSystemSettings()
                    }
                }
            }

            Section("Focus") {
                Toggle("Respect Focus", isOn: $state.respectFocus)
                Text("When enabled, Focus silences sound and trackpad haptics. The keyboard signal remains at a reduced intensity.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Energy") {
                Toggle("Animate the keyboard while agents run", isOn: $state.runningGlowEnabled)
                Text("Off by default. Completion signals still play.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Local history") {
                LabeledContent("Retention", value: "3 signal records")
                Text("CodexWave stores timestamps, source, outcome, and project name only. Prompt and assistant text are not stored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Clear Signal History", role: .destructive) {
                    state.clearHistory()
                }
                .disabled(state.recent.isEmpty)
            }
        }
        .settingsFormAppearance()
        .onAppear { loginItems.refresh() }
    }

    private var loginItemBinding: Binding<Bool> {
        Binding(
            get: { loginItems.isEnabled },
            set: { loginItems.setEnabled($0) }
        )
    }
}

private struct SignalSettingsView: View {
    @ObservedObject var state: AppState

    var body: some View {
        Form {
            Section("Keyboard signal") {
                Picker("Pattern", selection: $state.selectedPattern) {
                    ForEach(AnimationPattern.allCases) { pattern in
                        Label(pattern.displayName, systemImage: pattern.symbolName).tag(pattern)
                    }
                }

                Slider(
                    value: $state.intensity,
                    in: IntensitySetting.minimum...IntensitySetting.maximum,
                    step: 0.05
                ) {
                    Text("Intensity")
                } minimumValueLabel: {
                    Text("Low")
                        .foregroundStyle(SettingsPalette.secondaryText)
                } maximumValueLabel: {
                    Text("\(Int((state.intensity * 100).rounded()))%")
                        .foregroundStyle(SettingsPalette.secondaryText)
                }
                .accessibilityValue("\(Int((state.intensity * 100).rounded())) percent")

                Button("Test Keyboard Signal") {
                    state.testAnimation()
                }
                .buttonStyle(.bordered)
            }

            Section("Feedback") {
                Toggle("Trackpad haptics", isOn: $state.hapticEnabled)
                if state.hapticEnabled {
                    Slider(value: $state.hapticDuration, in: 0.5...10, step: 0.5) {
                        Text("Haptic duration")
                    } minimumValueLabel: {
                        Text("0.5s")
                        .foregroundStyle(SettingsPalette.secondaryText)
                    } maximumValueLabel: {
                        Text(String(format: "%.1fs", state.hapticDuration))
                        .foregroundStyle(SettingsPalette.secondaryText)
                    }
                    .accessibilityValue(String(format: "%.1f seconds", state.hapticDuration))
                }
                Toggle("Completion sound", isOn: $state.soundEnabled)
            }

            Section("Ambient sensor") {
                Toggle("Skip keyboard effects in bright rooms", isOn: $state.ambientLightEnabled)
                Text("Applies to running waves, tests, and approval lights. Sound and haptics keep their own settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LabeledContent("Ambient light", value: state.currentLux >= 0 ? "\(Int(state.currentLux)) lux" : "Unavailable")
                if let warning = state.ambientLightWarning {
                    Label(warning, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if state.ambientLightEnabled {
                    Slider(value: $state.ambientLightThreshold, in: 50...2000, step: 50) {
                        Text("Limit (lux)")
                    } minimumValueLabel: {
                        Text("50")
                        .foregroundStyle(SettingsPalette.secondaryText)
                    } maximumValueLabel: {
                        Text("\(Int(state.ambientLightThreshold)) lux")
                        .foregroundStyle(SettingsPalette.secondaryText)
                    }
                    .accessibilityValue("\(Int(state.ambientLightThreshold)) lux")
                    Button("Use 150 lux default") {
                        state.ambientLightThreshold = SmartLightPolicy.defaultThreshold
                    }
                    Text("CodexWave uses 150 lux by default. macOS can also suppress the keyboard light independently.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .settingsFormAppearance()
    }
}

private struct AgentSettingsView: View {
    @ObservedObject var state: AppState
    @State private var confirmReplacement = false

    var body: some View {
        Form {
            Section("Watch") {
                ForEach(WatchedAgent.allCases) { agent in
                    Toggle(agent.settingsLabel, isOn: enabledBinding(for: agent))
                }
                Text("Idle interactive terminals are ignored. Pi and integrated Claude sessions report activity events. Other agents use explicit one-shot commands.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Claude activity integration") {
                LabeledContent("Status", value: state.claudeInstalled ? "Installed" : "Not installed")
                Text("Tracks interactive work, permission prompts, response endings, and reported API failures. Existing hooks are preserved.")
                    .font(.caption).foregroundStyle(.secondary)
                Button(state.claudeInstalled ? "Remove Claude Integration" : "Install Claude Integration") {
                    state.setClaudeIntegration(installed: !state.claudeInstalled)
                }
                if !state.claudeMessage.isEmpty {
                    Text(state.claudeMessage).font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("Pi activity integration") {
                LabeledContent("Status", value: piHookStatusText)
                Text(piHookExplanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                switch state.piHookStatus {
                case .installed:
                    Button("Remove Pi Integration", role: .destructive) {
                        state.removePiHook()
                    }
                case .needsUpdate:
                    Button("Update Pi Integration") {
                        state.installPiHook()
                    }
                case .notInstalled:
                    Button("Install Pi Integration") {
                        state.installPiHook()
                    }
                case .conflict:
                    EmptyView()
                }

                if !state.piHookMessage.isEmpty {
                    Text(state.piHookMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                Text("Only the event state, process ID, and final project folder name are passed locally to CodexWave.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Codex turn hook") {
                LabeledContent("Status", value: hookStatusText)
                Text(hookExplanation)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                switch state.hookStatus {
                case .installed:
                    Button(state.hookCanRestorePrevious ? "Remove and Restore Previous Hook" : "Remove Hook",
                           role: .destructive) {
                        state.removeHook()
                    }
                case .otherNotify:
                    Button("Replace Existing Hook…") {
                        confirmReplacement = true
                    }
                case .missingConfig, .notInstalled:
                    Button("Install Codex Hook") {
                        state.installHook()
                    }
                }

                if !state.hookMessage.isEmpty {
                    Text(state.hookMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }

                Text("The hook passes only the event type and final project folder name. Temporary files are deleted after use.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .settingsFormAppearance()
        .onAppear {
            state.refreshClaudeStatus()
            state.refreshPiHookStatus()
            state.refreshHookStatus()
        }
        .confirmationDialog(
            "Replace the existing Codex notify command?",
            isPresented: $confirmReplacement,
            titleVisibility: .visible
        ) {
            Button("Replace and Keep Backup", role: .destructive) {
                state.installHook(replacingExisting: true)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("CodexWave will preserve the current notify command and restore it in place when you remove the hook. Other config changes remain untouched.")
        }
    }

    private func enabledBinding(for agent: WatchedAgent) -> Binding<Bool> {
        Binding(
            get: { state.isAgentEnabled(agent) },
            set: { state.setAgent(agent, enabled: $0) }
        )
    }

    private var hookStatusText: String {
        switch state.hookStatus {
        case .installed: return "Installed"
        case .otherNotify: return "Another notify command is configured"
        case .missingConfig: return "Codex config not created yet"
        case .notInstalled: return "Not installed"
        }
    }

    private var piHookStatusText: String {
        switch state.piHookStatus {
        case .installed: return "Installed"
        case .needsUpdate: return "Update available"
        case .notInstalled: return "Not installed"
        case .conflict: return "Existing file left unchanged"
        }
    }

    private var piHookExplanation: String {
        switch state.piHookStatus {
        case .installed:
            return "Pi reports when real agent work starts and when it settles. An idle Pi prompt stays idle in CodexWave."
        case .needsUpdate:
            return "Update the managed extension, then run /reload in open Pi sessions."
        case .notInstalled:
            return "Install the local extension for accurate Pi activity. Open Pi sessions need /reload once."
        case .conflict:
            return "~/.pi/agent/extensions/codexwave.ts already contains something else. CodexWave will not overwrite it."
        }
    }

    private var hookExplanation: String {
        switch state.hookStatus {
        case .installed:
            return "Codex turns can signal completion without waiting for the CLI process to exit."
        case .otherNotify:
            return "Installing CodexWave will replace the current notify command after confirmation and keep a private backup."
        case .missingConfig, .notInstalled:
            return "Optional. Adds a local notify command to ~/.codex/config.toml."
        }
    }
}
