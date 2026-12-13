import XCTest
@testable import CodexWaveCore

final class ProcessOriginPolicyTests: XCTestCase {
    private struct Case {
        let name: String
        let owner: String?
        let tty: Bool
        let tracked: Bool
    }

    func testOriginTable() {
        let cases: [Case] = [
            // CodexBar runs `agy -p /usage` through Foundation.Process with pipes.
            Case(name: "CodexBar usage probe", owner: "com.steipete.codexbar", tty: false, tracked: false),
            Case(name: "CodexBar debug build probe", owner: "com.steipete.codexbar.debug", tty: false, tracked: false),
            // The codexbar CLI lives in CodexBar.app, so a terminal-launched CLI probe has a TTY and CodexBar's id.
            Case(name: "codexbar CLI probe in a terminal", owner: "com.steipete.codexbar", tty: true, tracked: false),
            Case(name: "CodexBar debug build with PTY", owner: "com.steipete.codexbar.debug", tty: true, tracked: false),
            Case(name: "unknown GUI app without TTY", owner: "com.example.Monitor", tty: false, tracked: false),
            Case(name: "unknown GUI app with PTY", owner: "com.example.AgentHost", tty: true, tracked: true),
            Case(name: "Terminal", owner: "com.apple.Terminal", tty: true, tracked: true),
            Case(name: "iTerm2", owner: "com.googlecode.iterm2", tty: true, tracked: true),
            Case(name: "Ghostty", owner: "com.mitchellh.ghostty", tty: true, tracked: true),
            Case(name: "Warp Preview without TTY", owner: "dev.warp.Warp-Preview", tty: false, tracked: true),
            Case(name: "VS Code task without TTY", owner: "com.microsoft.VSCode", tty: false, tracked: true),
            Case(name: "VS Code Insiders without TTY", owner: "com.microsoft.VSCodeInsiders", tty: false, tracked: true),
            Case(name: "Cursor without TTY", owner: "com.todesktop.230313mzl4w4u92", tty: false, tracked: true),
            Case(name: "Zed without TTY", owner: "dev.zed.Zed", tty: false, tracked: true),
            Case(name: "JetBrains without TTY", owner: "com.jetbrains.intellij", tty: false, tracked: true),
            Case(name: "Xcode without TTY", owner: "com.apple.dt.Xcode", tty: false, tracked: true),
            Case(name: "Claude desktop without TTY", owner: "com.anthropic.claudefordesktop", tty: false, tracked: true),
            Case(name: "T3 Code host without TTY", owner: "com.t3tools.t3code", tty: false, tracked: true),
            Case(name: "Superset host without TTY", owner: "sh.superset.desktop", tty: false, tracked: true),
            Case(name: "tmux or ssh pane", owner: nil, tty: true, tracked: true),
            Case(name: "launchd or cron job", owner: nil, tty: false, tracked: true),
            // A prefix must not match a lookalike outside the family.
            Case(name: "jetbrains lookalike", owner: "com.jetbrainsfan.tool", tty: false, tracked: false)
        ]
        for item in cases {
            XCTAssertEqual(ProcessOriginPolicy.isUserInitiated(ownerBundleID: item.owner, hasControllingTerminal: item.tty),
                           item.tracked, item.name)
            XCTAssertEqual(ProcessOriginPolicy.isUserInitiated(snapshot(pid: 7, owner: item.owner, tty: item.tty)),
                           item.tracked, item.name)
        }
    }

    func testFilterKeepsFirstVerdictUntilProcessExits() {
        var filter = ProcessOriginFilter()
        let probe = snapshot(pid: 10, owner: "com.steipete.codexbar", tty: false)
        let run = snapshot(pid: 20, owner: "com.apple.Terminal", tty: false)
        XCTAssertEqual(filter.userInitiated([probe, run]).compactMap(\.session.processID), [20])

        // CodexBar quits and its child is reparented to launchd: still ignored.
        var orphan = probe
        orphan.session.ownerBundleID = nil
        // A failed ancestry lookup drops the terminal owner: still tracked.
        var unresolved = run
        unresolved.session.ownerBundleID = "com.example.Unknown"
        XCTAssertEqual(filter.userInitiated([orphan, unresolved]).compactMap(\.session.processID), [20])

        // After the probe exits, a new process with the same pid is judged afresh.
        XCTAssertEqual(filter.userInitiated([run]).compactMap(\.session.processID), [20])
        let reused = snapshot(pid: 10, owner: nil, tty: false)
        XCTAssertEqual(filter.userInitiated([reused, run]).compactMap(\.session.processID), [10, 20])
    }

    func testPidReuseWithNewBirthIsJudgedSeparately() {
        var filter = ProcessOriginFilter()
        XCTAssertTrue(filter.userInitiated([snapshot(pid: 10, owner: "com.steipete.codexbar", tty: false)]).isEmpty)
        let reused = snapshot(pid: 10, birth: 99, owner: "com.apple.Terminal", tty: true)
        XCTAssertEqual(filter.userInitiated([reused]).compactMap(\.session.processID), [10])
    }

    @MainActor
    func testRepeatedProbesNeverReachTheTracker() {
        let tracker = ActivityTracker()
        var outcomes: [Int32?] = []
        tracker.onOutcome = { session, _ in outcomes.append(session.processID) }
        var filter = ProcessOriginFilter()
        let run = snapshot(pid: 500, owner: "com.googlecode.iterm2", tty: true)

        // Three probe cycles, each a fresh process, alongside one real terminal run.
        for pid in Int32(100)...Int32(102) {
            let probe = snapshot(pid: pid, owner: "com.steipete.codexbar", tty: false)
            tracker.apply(filter.userInitiated([probe, run]))
            tracker.apply(filter.userInitiated([run]))
        }
        XCTAssertTrue(outcomes.isEmpty)
        XCTAssertEqual(tracker.sessions.values.compactMap(\.processID), [500])

        tracker.apply(filter.userInitiated([]))
        XCTAssertEqual(outcomes, [500])
    }

    private func snapshot(pid: Int32, birth: UInt64? = nil, owner: String?, tty: Bool) -> ProcessSessionSnapshot {
        ProcessSessionSnapshot(session: ActivitySession(agent: .antigravity, processID: pid, birth: birth ?? UInt64(pid),
            project: nil, source: .process, ownerBundleID: owner), ancestors: [], hasControllingTerminal: tty)
    }
}
