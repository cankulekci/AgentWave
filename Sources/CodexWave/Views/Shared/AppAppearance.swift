import AppKit
import SwiftUI

enum AppAppearance {
    static let secondaryText = Color(red: 194 / 255, green: 194 / 255, blue: 200 / 255)
    static let accent = Color(red: 139 / 255, green: 197 / 255, blue: 255 / 255)
    static let success = Color(red: 129 / 255, green: 217 / 255, blue: 157 / 255)
    static let warning = Color(red: 255 / 255, green: 208 / 255, blue: 128 / 255)
    static let failure = Color(red: 255 / 255, green: 162 / 255, blue: 155 / 255)

    @MainActor
    static func apply() {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }
}

extension View {
    func codexWaveAppearance() -> some View {
        preferredColorScheme(.dark)
            .tint(AppAppearance.accent)
    }
}
