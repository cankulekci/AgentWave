import SwiftUI
import CodexWaveCore

struct SignalProfilesView: View {
    @ObservedObject var state: AppState
    @Binding var agent: IntegrationID
    @Binding var kind: SignalKind

    private var custom: Bool { state.profiles[SignalProfile.key(integration: agent, kind: kind)] != nil }
    private var profile: SignalProfile { state.resolvedProfile(agent: agent, kind: kind) }

    var body: some View {
        Form {
            Section("Choose a signal") {
                Picker("Integration", selection: $agent) {
                    Section("Agents") {
                        ForEach(IntegrationID.agents) { Text($0.displayName).tag($0) }
                    }
                    Section("Hosts") {
                        ForEach(IntegrationID.hosts) { Text($0.displayName).tag($0) }
                    }
                }
                Picker("Event", selection: $kind) {
                    Text("Completion / process ended").tag(SignalKind.success)
                    Text("Failure").tag(SignalKind.failure)
                    Text("Cancelled").tag(SignalKind.cancelled)
                    Text("Needs approval").tag(SignalKind.approval)
                    Text("Waiting for input").tag(SignalKind.input)
                }
                Toggle("Use a custom profile", isOn: Binding(get: { custom }, set: { enabled in
                    state.saveProfile(enabled ? profile : nil, agent: agent, kind: kind)
                }))
                Text(capabilityNote)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Feedback") {
                Picker("Pattern", selection: binding(\.pattern)) {
                    ForEach(SignalPattern.allCases) { Text($0.displayName).tag($0) }
                }
                Toggle("Keyboard light", isOn: binding(\.light))
                Toggle("Sound", isOn: binding(\.sound))
                Slider(value: binding(\.hapticDuration), in: 0...10, step: 0.5) {
                    Text("Haptics: \(profile.hapticDuration, specifier: "%.1f")s")
                }
                .accessibilityValue(String(format: "%.1f seconds", profile.hapticDuration))
                Slider(value: binding(\.intensity), in: 0.25...1, step: 0.05) {
                    Text("Intensity: \(Int(profile.intensity * 100))%")
                }
                .accessibilityValue("\(Int((profile.intensity * 100).rounded())) percent")
            }
            .disabled(!custom)
            Section {
                HStack {
                    Menu("Use Preset") {
                        Button("Light only") { save(SignalProfile(hapticDuration: 0)) }
                        Button("Two short taps") { save(SignalProfile(pattern: .singlePulse, light: false, hapticDuration: kind.hapticInterval * 2)) }
                        Button("Light and sound") { save(SignalProfile(pattern: .severalPulses, sound: true, hapticDuration: 0)) }
                    }
                    Button("Preview Signal") { state.previewProfile(agent: agent, kind: kind) }
                    if custom { Button("Reset to Global") { state.saveProfile(nil, agent: agent, kind: kind) } }
                }
                Text("Preview uses this profile and respects ambient-light protection, macOS keyboard suppression, and Focus.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .settingsFormAppearance()
    }

    private var capabilityNote: String {
        let supported = agent.capabilities.labels.joined(separator: ", ")
        return "\(agent.displayName) reports: \(supported). Events outside this list never signal; process exit alone does not establish success or failure."
    }

    private func save(_ profile: SignalProfile) { state.saveProfile(profile, agent: agent, kind: kind) }
    private func binding<T>(_ path: WritableKeyPath<SignalProfile, T>) -> Binding<T> {
        Binding(get: { profile[keyPath: path] }, set: { value in
            var updated = profile
            updated[keyPath: path] = value
            save(updated)
        })
    }
}
