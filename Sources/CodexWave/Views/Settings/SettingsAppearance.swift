import SwiftUI

enum SettingsPalette {
    static let secondaryText = AppAppearance.secondaryText
}

enum SettingsPane: String, CaseIterable, Identifiable {
    case general = "General"
    case signals = "Signals"
    case profiles = "Profiles"
    case activity = "Activity"
    case agents = "Agents"
    case updates = "Updates"

    var id: String { rawValue }
}

struct SettingsPaneContainer<Content: View>: View {
    @Binding var selection: SettingsPane
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Picker("Settings section", selection: $selection) {
                ForEach(SettingsPane.allCases) { pane in
                    Text(pane.rawValue).tag(pane)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .codexWaveAppearance()
    }
}

private struct SettingsFormAppearance: ViewModifier {
    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            .controlSize(.regular)
    }
}

extension View {
    func settingsFormAppearance() -> some View {
        modifier(SettingsFormAppearance())
    }
}
