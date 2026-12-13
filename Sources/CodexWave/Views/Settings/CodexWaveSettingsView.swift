import SwiftUI
import ServiceManagement
import CodexWaveCore

struct CodexWaveSettingsView: View {
    @ObservedObject private var state: AppState
    @ObservedObject private var loginItems: LoginItemManager
    @ObservedObject private var updates: UpdateManager
    @State private var selectedPane: SettingsPane = .general
    @State private var profileAgent: IntegrationID = .claude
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
    @ObservedObject var backlight: KeyboardBacklightController

    init(state: AppState) {
        self.state = state
        self.backlight = state.backlight
    }

    var body: some View {
        Form {
            if backlight.idleTimeoutNeedsRepair {
                Section {
                    Label("Your keyboard backlight's inactivity timeout is set to one hour", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(AppAppearance.warning)
                    Text("An earlier CodexWave version changed this setting during an effect and was stopped before it could restore it. CodexWave now restores it automatically, but the original value is unknown. Choose your preferred timeout under Keyboard → Turn keyboard backlight off after inactivity.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Open Keyboard Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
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
        .onAppear { backlight.refreshIdleTimeoutRepair() }
    }
}

private struct AgentSettingsView: View {
    @ObservedObject var state: AppState
    @ObservedObject var registry: IntegrationRegistry
    @State private var confirmReplacement = false

    init(state: AppState) {
        self.state = state
        self.registry = state.registry
    }

    var body: some View {
        Form {
            Section("Agents") {
                ForEach(IntegrationID.agents) { integration in
                    row(for: integration)
                }
                Text("Idle interactive terminals are ignored. Integrations report activity events; agents without one use explicit one-shot commands. \"Live verified\" appears only after a real session has reported through the integration.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Hosts") {
                ForEach(IntegrationID.hosts) { integration in
                    row(for: integration)
                }
                Text("A host runs agents on your behalf. Its switch governs every session that runs inside it, including agents with their own integration.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if state.hookStatus != .missingConfig || state.hookCanRestorePrevious {
                Section("Codex legacy notify") {
                    LabeledContent("Status", value: hookStatusText)
                    Text(hookExplanation)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    switch state.hookStatus {
                    case .installed:
                        Button(state.hookCanRestorePrevious ? "Remove and Restore Previous Notify" : "Remove Legacy Notify",
                               role: .destructive) {
                            state.removeHook()
                        }
                    case .otherNotify, .missingConfig, .notInstalled:
                        EmptyView()
                    }
                    if !state.hookMessage.isEmpty {
                        Text(state.hookMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
            }
        }
        .settingsFormAppearance()
        .onAppear {
            registry.refreshAll()
            state.refreshHookStatus()
        }
    }

    private func row(for integration: IntegrationID) -> some View {
        IntegrationRowView(
            row: registry.row(for: integration, enabled: state.isEnabled(integration)),
            toggle: { state.setIntegration(integration, enabled: $0) },
            install: { registry.install(integration) },
            remove: { registry.remove(integration) },
            hostAction: integration.role == .host ? { state.hosts.perform($0, on: integration) } : nil
        )
    }

    private var hookStatusText: String {
        switch state.hookStatus {
        case .installed: return "CodexWave notify entry present"
        case .otherNotify: return "Another tool owns the notify setting"
        case .missingConfig: return "Codex config not created yet"
        case .notInstalled: return "No notify entry"
        }
    }

    private var hookExplanation: String {
        switch state.hookStatus {
        case .installed:
            return "Earlier versions reported Codex turn completion through the root notify setting. The Codex hooks above replace it; while they are installed, notify events are ignored."
        case .otherNotify:
            return "The notify setting in ~/.codex/config.toml belongs to another tool and is left unchanged. Codex activity comes from the hooks above."
        case .missingConfig, .notInstalled:
            return "Codex activity comes from the hooks above. No notify entry is needed."
        }
    }
}
