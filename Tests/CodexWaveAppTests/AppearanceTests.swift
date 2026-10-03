import AppKit
import XCTest
@testable import CodexWave

final class AppearanceTests: XCTestCase {
    @MainActor
    func testDarkAppearanceOverridesInheritedThemeForWindowsAndPanels() async {
        let application = NSApplication.shared
        let previous = application.appearance
        defer { application.appearance = previous }

        for inherited in [NSAppearance.Name.aqua, .darkAqua] {
            application.appearance = NSAppearance(named: inherited)
            AppAppearance.apply()

            let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
            let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
            for surface in [window, panel] {
                XCTAssertEqual(surface.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), .darkAqua)
            }
        }
    }
}
