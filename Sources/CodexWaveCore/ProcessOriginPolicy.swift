import Foundation

/// Decides whether a matched one-shot process was started by a person.
///
/// Process tracking turns any `agy -p`, `claude -p`, `codex exec`, and similar
/// run into Running and then Ended. Other menu-bar apps run the same CLIs as
/// background probes (CodexBar polls `agy -p /usage` every few minutes), and
/// those must not light the keyboard or play a sound.
///
/// The rule uses how the process was launched, not what it is called:
///
/// 0. A process owned by a known usage monitor is never tracked, even with a
///    TTY. CodexBar ships its `codexbar` CLI and watchdog inside its app
///    bundle, so their probes resolve to CodexBar's bundle id too, including
///    when the CLI runs in a terminal.
/// 1. A process with a controlling terminal is tracked. Terminal Terminal
///    emulators, IDE terminals, tmux, ssh, and PTY-based agent hosts give their
///    children a TTY; a GUI app's `Process`/`NSTask` with pipes does not.
/// 2. A process without a TTY and without an owning app (launchd, cron, a
///    reparented child) is tracked, which keeps the previous behavior.
/// 3. A process without a TTY whose owning app is a terminal, IDE, or known
///    agent host is tracked. Those apps sometimes run tasks without a PTY.
/// 4. Anything else, a process without a TTY owned by some other app, is that
///    app's own automation and is ignored.
///
/// There is no lifetime threshold: a probe that calls a model takes as long as
/// a short real run, so any cutoff would either miss probes or hide real runs.
public enum ProcessOriginPolicy {
    /// Apps that run agent CLIs only to read quotas and usage. A prefix also
    /// covers debug builds such as `com.steipete.codexbar.debug`.
    public static let usageMonitorBundleIDPrefixes: [String] = [
        "com.steipete.codexbar"   // CodexBar app, CLI, and watchdog
    ]

    public static func isUsageMonitor(_ bundleID: String) -> Bool {
        usageMonitorBundleIDPrefixes.contains { bundleID.hasPrefix($0) }
    }

    /// Bundle identifiers of apps whose child processes are user work even
    /// without a TTY. Prefix entries end in "." or name a product family.
    public static let interactiveHostBundleIDs: Set<String> = [
        // Terminal emulators
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty",
        "org.alacritty",
        "com.github.wez.wezterm",
        "co.zeit.hyper",
        "org.tabby",
        // Editors and IDEs
        "com.apple.dt.Xcode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.exafunction.windsurf",
        "com.vscodium",
        "com.panic.Nova",
        "com.google.android.studio",
        "org.gnu.Emacs",
        "org.vim.MacVim",
        // Agent hosts
        "com.anthropic.claudefordesktop"
    ]

    public static let interactiveHostBundleIDPrefixes: [String] = [
        "dev.warp.Warp",          // Warp Stable, Preview, Beta
        "com.microsoft.VSCode",   // VS Code and Insiders
        "dev.zed.Zed",            // Zed and Zed Preview
        "com.jetbrains.",         // IntelliJ family
        "com.sublimetext."
    ]

    /// Host integrations (T3 Code, Orca, Superset) also count, so their
    /// headless agent runs keep signalling.
    public static func isInteractiveHost(_ bundleID: String) -> Bool {
        interactiveHostBundleIDs.contains(bundleID)
            || interactiveHostBundleIDPrefixes.contains { bundleID.hasPrefix($0) }
            || IntegrationID.hostIntegration(forBundleID: bundleID) != nil
    }

    public static func isUserInitiated(ownerBundleID: String?, hasControllingTerminal: Bool) -> Bool {
        if let ownerBundleID, isUsageMonitor(ownerBundleID) { return false }
        if hasControllingTerminal { return true }
        guard let ownerBundleID else { return true }
        return isInteractiveHost(ownerBundleID)
    }

    public static func isUserInitiated(_ snapshot: ProcessSessionSnapshot) -> Bool {
        isUserInitiated(ownerBundleID: snapshot.session.ownerBundleID,
                        hasControllingTerminal: snapshot.hasControllingTerminal)
    }
}

/// Applies `ProcessOriginPolicy` across scans. Each process is judged once,
/// when it is first seen, and the verdict is kept until it exits. If the
/// owning app quits mid-run, its child is reparented to launchd and would
/// otherwise become an unowned, tracked process whose exit plays a signal.
/// The reverse matters too: a tracked run must not disappear early, and fire
/// Ended, because one later ancestry lookup lost a race.
public struct ProcessOriginFilter: Sendable {
    private var verdicts: [String: Bool] = [:]

    public init() {}

    public mutating func userInitiated(_ snapshots: [ProcessSessionSnapshot]) -> [ProcessSessionSnapshot] {
        let live = Set(snapshots.map(\.session.id))
        verdicts = verdicts.filter { live.contains($0.key) }
        var result: [ProcessSessionSnapshot] = []
        for snapshot in snapshots {
            let id = snapshot.session.id
            let tracked = verdicts[id] ?? ProcessOriginPolicy.isUserInitiated(snapshot)
            verdicts[id] = tracked
            if tracked { result.append(snapshot) }
        }
        return result
    }
}
