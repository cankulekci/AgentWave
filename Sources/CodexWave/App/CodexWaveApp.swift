import AppKit
import SwiftUI

@main
struct CodexWaveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()
    @StateObject private var loginItems = LoginItemManager()

    var body: some Scene {
        MenuBarExtra("CodexWave", systemImage: state.menuIcon) {
            MenuPopoverView(state: state)
        }
        .menuBarExtraStyle(.window)
        .commands {
            SignalCommands(state: state)
        }

        Settings {
            CodexWaveSettingsView(state: state, loginItems: loginItems)
        }
    }
}

private struct SignalCommands: Commands {
    @ObservedObject var state: AppState

    var body: some Commands {
        CommandMenu("Signal") {
            Button("Test \(state.selectedPattern.displayName)") {
                state.testAnimation()
            }
            .keyboardShortcut(.space, modifiers: [.command, .shift])

            Button(state.isWatching ? "Pause Monitoring" : "Resume Monitoring") {
                state.toggleWatching()
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
