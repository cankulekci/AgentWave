import SwiftUI

struct UpdatesSettingsView: View {
    @ObservedObject var updates: UpdateManager

    var body: some View {
        Form {
            Section("Software Update") {
                LabeledContent("Installed version", value: updates.version)
                Toggle("Check for updates automatically", isOn: $updates.automaticallyChecks)
                Text("Checks once a day while CodexWave is running. You choose when to install and restart.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Check for Updates…") { updates.check() }
                        .disabled(!updates.canCheck)
                    if updates.isChecking {
                        ProgressView().controlSize(.small)
                            .accessibilityLabel("Checking for updates")
                    }
                }
                Text(updates.status).font(.callout).textSelection(.enabled)
                if let date = updates.lastChecked {
                    LabeledContent("Last checked", value: date.formatted(date: .abbreviated, time: .shortened))
                }
            }
        }
        .settingsFormAppearance()
    }
}
