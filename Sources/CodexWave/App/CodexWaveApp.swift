import AppKit
import SwiftUI

@main
struct CodexWaveApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()
    @StateObject private var loginItems = LoginItemManager()
    @StateObject private var updates = UpdateManager.shared

    var body: some Scene {
        MenuBarExtra("CodexWave", systemImage: state.menuIcon) {
            MenuPopoverView(state: state, updates: updates)
        }
        .menuBarExtraStyle(.window)
        .commands {
            SignalCommands(state: state)
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updates.check() }
                    .disabled(!updates.canCheck || updates.isConnecting)
            }
        }

        Settings {
            CodexWaveSettingsView(state: state, loginItems: loginItems, updates: updates)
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
        UpdateManager.shared.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
