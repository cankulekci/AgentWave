import SwiftUI

enum SettingsPalette {
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let accent = Color(nsColor: .controlAccentColor)
    static let secondaryText = Color(nsColor: .secondaryLabelColor)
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

/// One native canvas for the selector and every form, in either appearance.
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
            .padding(.horizontal, 20)
            .padding(.vertical, 16)

            Divider()

            content()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // Settings intentionally uses one opaque system surface: wallpaper and
        // nested scroll backgrounds must not give adjacent panes different hues.
        .background(SettingsPalette.canvas)
        .tint(SettingsPalette.accent)
    }
}

private struct SettingsFormAppearance: ViewModifier {
    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .controlSize(.regular)
    }
}

extension View {
    func settingsFormAppearance() -> some View {
        modifier(SettingsFormAppearance())
    }
}
