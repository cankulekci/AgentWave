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

        Window("Signal Studio", id: "signal-studio") {
            SignalStudioView(state: state)
        }
        .defaultSize(width: 960, height: 640)
        .windowResizability(.contentMinSize)

        Settings {
            CodexWaveSettingsView(state: state, loginItems: loginItems)
        }
    }
}

private struct SignalCommands: Commands {
    @ObservedObject var state: AppState
    @Environment(\.openWindow) private var openWindow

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

            Divider()

            Button(state.isMutedNow ? "End Quiet Mode" : "Quiet for 15 Minutes") {
                state.isMutedNow ? state.clearMute() : state.muteForFifteenMinutes()
            }
            .keyboardShortcut("q", modifiers: [.command, .shift])

            Divider()

            Button("Open Signal Studio") {
                openWindow(id: "signal-studio")
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        closeRestoredStudioWindows()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func closeRestoredStudioWindows() {
        for window in NSApp.windows where isSignalStudio(window) {
            window.isRestorable = false
            window.close()
        }
    }

    private func isSignalStudio(_ window: NSWindow) -> Bool {
        window.identifier?.rawValue == "signal-studio" || window.title == "Signal Studio"
    }
}
