import SwiftUI
import ServiceManagement
import CodexWaveCore

struct CodexWaveSettingsView: View {
    @ObservedObject private var state: AppState
    @ObservedObject private var loginItems: LoginItemManager

    init(state: AppState, loginItems: LoginItemManager) {
        self.state = state
        self.loginItems = loginItems
    }

    var body: some View {
        TabView {
            GeneralSettingsView(state: state, loginItems: loginItems)
                .tabItem { Label("General", systemImage: "gearshape") }

            SignalSettingsView(state: state)
                .tabItem { Label("Signals", systemImage: "waveform.path.ecg") }

            AgentSettingsView(state: state)
                .tabItem { Label("Agents", systemImage: "terminal") }
        }
        .frame(width: 620, height: 470)
        .scenePadding()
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
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(loginItems.status == .requiresApproval ? .orange : .secondary)
                }

                if loginItems.status == .requiresApproval {
                    Button("Open Login Items") {
                        loginItems.openSystemSettings()
                    }
                }
            }

            Section("Quiet behavior") {
                Toggle("Respect Focus", isOn: $state.respectFocus)
                Text("When enabled, Focus and Quiet mode silence sound and trackpad haptics. The keyboard signal remains at a reduced intensity.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Energy") {
                Toggle("Animate the keyboard while agents run", isOn: $state.runningGlowEnabled)
                Text("Off by default. Completion signals still play; disabling the continuous run glow greatly reduces hardware activity.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Local history") {
                LabeledContent("Retention", value: "50 signal records")
                Text("CodexWave stores timestamps, source, outcome, and project name only. Prompt and assistant text are not stored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Clear Signal History", role: .destructive) {
                    state.clearHistory()
                }
                .disabled(state.recent.isEmpty)
            }

            Section("Support") {
                Button("Copy Diagnostics") {
                    state.copyDiagnostics()
                }
                Text("Copies version, backend, hook, and monitor state. Process arguments and project paths are omitted.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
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

                LabeledContent("Intensity") {
                    HStack {
                        Slider(
                            value: $state.intensity,
                            in: IntensitySetting.minimum...IntensitySetting.maximum,
                            step: 0.05
                        ) {
                            Text("Signal intensity")
                        }
                        Text("\(Int((state.intensity * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 38, alignment: .trailing)
                    }
                    .frame(width: 290)
                }

                Button("Test Signal", systemImage: "play.fill") {
                    state.testAnimation()
                }
                .buttonStyle(.borderedProminent)
            }

            Section("Feedback") {
                Toggle("Trackpad haptics", isOn: $state.hapticEnabled)
                if state.hapticEnabled {
                    LabeledContent("Haptic duration") {
                        HStack {
                            Slider(value: $state.hapticDuration, in: 0.5...10, step: 0.5) {
                                Text("Trackpad haptic duration")
                            }
                            Text(String(format: "%.1f s", state.hapticDuration))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .trailing)
                        }
                        .frame(width: 290)
                    }
                }
                Toggle("Completion sound", isOn: $state.soundEnabled)
            }

            Section("Ambient sensor") {
                Toggle("Smart Light", isOn: $state.ambientLightEnabled)
                Text("When enabled, non-approval signals are skipped above the threshold. The sensor value is an approximate system reading, not calibrated lux.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if state.ambientLightEnabled {
                    LabeledContent("Threshold") {
                        HStack {
                            Slider(value: $state.ambientLightThreshold, in: 50...2000, step: 50) {
                                Text("Ambient reading threshold")
                            }
                            Text("\(Int(state.ambientLightThreshold))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 40, alignment: .trailing)
                        }
                        .frame(width: 290)
                    }
                }
            }
        }
        .formStyle(.grouped)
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
                Text("Antigravity can remain active between tasks, so it is off by default.")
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
            }

            Section("Privacy") {
                Label("Hook payloads contain only event type and the final project folder name. Temporary files are consumed and deleted.", systemImage: "lock.shield")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear { state.refreshHookStatus() }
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
