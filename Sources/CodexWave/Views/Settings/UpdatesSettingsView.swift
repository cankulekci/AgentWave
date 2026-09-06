import SwiftUI

struct UpdatesSettingsView: View {
    @ObservedObject var updates: UpdateManager
    @State private var token = ""

    var body: some View {
        Form {
            Section("Software Update") {
                LabeledContent("Installed version", value: updates.version)
                LabeledContent("Channel", value: "Private preview")
                Toggle("Check for updates automatically", isOn: $updates.automaticallyChecks)
                Text("Checks once a day while CodexWave is running. You choose when to install and restart.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Check for Updates…") { updates.check() }
                        .disabled(!updates.canCheck || updates.isConnecting)
                    if updates.isConnecting { ProgressView().controlSize(.small) }
                }
                Text(updates.status).font(.callout).textSelection(.enabled)
                if let date = updates.lastChecked {
                    LabeledContent("Last checked", value: date.formatted(date: .abbreviated, time: .shortened))
                }
            }
            Section("GitHub access") {
                Picker("Sign in using", selection: $updates.credentialSource) {
                    ForEach(UpdateCredentialSource.allCases) { source in Text(source.rawValue).tag(source) }
                }
                .disabled(updates.isConnecting)
                Text("Updates come from the private cankulekci/CodexWave repository. Your GitHub account needs access.")
                    .font(.caption).foregroundStyle(.secondary)
                if updates.credentialSource == .githubCLI {
                    Text("Uses your existing GitHub CLI sign-in. To sign in from Terminal, run gh auth login.")
                        .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                } else {
                    SecureField("GitHub access token", text: $token)
                    Text("Use a fine-grained token with read access to this repository's Contents. The token is stored in this Mac's Keychain.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Save Token") {
                            updates.saveToken(token)
                            token = ""
                        }.disabled(token.isEmpty || updates.isConnecting)
                        Button("Remove Saved Token", role: .destructive) { updates.removeToken() }
                            .disabled(updates.isConnecting)
                    }
                }
            }
        }
        .settingsFormAppearance()
    }
}
