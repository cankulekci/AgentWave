import SwiftUI

struct ActivitySettingsView: View {
    @ObservedObject var state: AppState

    var body: some View {
        Form {
            Section("Notifications") {
                Toggle("Group nearby completions", isOn: $state.groupCompletions)
                Text("Completions arriving together share a signal when their profiles match. Approval and failure signals stay separate.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Silence completion sound in the owning app", isOn: $state.silenceForegroundSound)
                Text("Uses the owning app when it can be identified, including the terminal app. It cannot tell which terminal tab you are viewing.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Remind me about pending approvals", isOn: $state.approvalReminders)
                Text("Repeats every minute until work resumes or you mute that session's reminders in the menu.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Show macOS notifications", isOn: $state.notificationsEnabled)
                Text("Useful with an external display or when keyboard lighting is unavailable. Notifications contain the agent and project name.")
                    .font(.caption).foregroundStyle(.secondary)
                if state.notificationsEnabled {
                    Text(state.notificationStatus).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Last signal") {
                Text(state.lastDeliveryNote).font(.callout).textSelection(.enabled)
                LabeledContent("Monitoring", value: state.isWatching ? "Active" : "Paused")
                LabeledContent("Keyboard", value: state.backlight.isAvailable ? "Available" : "Unavailable")
                LabeledContent("Ambient reading", value: state.hasAmbientReading ? "\(Int(state.currentLux)) (approximate)" : "Unavailable")
            }
            Section("Terminal commands") {
                Text("Run tests, builds, or scripts through the command helper. Input, output, arguments, and exit status are preserved.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("codexwave run -- swift test")
                    .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                Button("Install Command Helper") { state.installCommandHelper() }
                if !state.cliMessage.isEmpty {
                    Text(state.cliMessage).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
        }
        .settingsFormAppearance()
    }
}
