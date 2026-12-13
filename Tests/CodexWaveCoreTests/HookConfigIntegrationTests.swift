import XCTest
@testable import CodexWaveCore

final class HookConfigIntegrationTests: XCTestCase {
    private let hook = "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("codexwave-integrations-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    /// Every file-backed integration, pointed at this test's directory.
    private var integrations: [(any HookIntegration, URL)] {
        let claude = directory.appendingPathComponent("claude/settings.json")
        let codex = directory.appendingPathComponent("codex/hooks.json")
        let cursor = directory.appendingPathComponent("cursor/hooks.json")
        let grok = directory.appendingPathComponent("grok/hooks/codexwave.json")
        let antigravity = directory.appendingPathComponent("gemini/config/hooks.json")
        return [(ClaudeIntegration(settingsURL: claude), claude), (CodexIntegration(hooksURL: codex), codex),
                (CursorIntegration(hooksURL: cursor), cursor), (GrokIntegration(hooksURL: grok), grok),
                (AntigravityIntegration(hooksURL: antigravity), antigravity)]
    }

    func testRegistryListsFiveDistinctFileBackedIntegrations() {
        let ids = HookConfigIntegrations.all.map(\.id)
        XCTAssertEqual(ids.count, 5)
        XCTAssertEqual(Set(ids).count, 5)
        XCTAssertEqual(ids, [.claude, .codex, .cursor, .grok, .antigravity])
        for integration in HookConfigIntegrations.all {
            XCTAssertTrue(integration.configurationDescription.hasPrefix("~/"), integration.id.rawValue)
            XCTAssertFalse(integration.setupNote.isEmpty, integration.id.rawValue)
        }
        XCTAssertEqual(CodexIntegration().hooksURL.path, FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/hooks.json").path)
        XCTAssertEqual(GrokIntegration().hooksURL.path, FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".grok/hooks/codexwave.json").path)
        XCTAssertEqual(AntigravityIntegration().hooksURL.path, FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/config/hooks.json").path)
        XCTAssertEqual(CursorIntegration().hooksURL.path, FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor/hooks.json").path)
    }

    func testInstallStatusAndRemoveInTemporaryHomes() throws {
        for (integration, url) in integrations {
            let name = integration.id.rawValue
            XCTAssertEqual(integration.status(hookPath: hook), .notInstalled, name)
            XCTAssertFalse(try integration.remove(hookPath: hook), "\(name): nothing to remove")
            XCTAssertTrue(try integration.install(hookPath: hook), name)
            XCTAssertEqual(integration.status(hookPath: hook), .installed, name)
            XCTAssertFalse(try integration.install(hookPath: hook), "\(name): a second install writes nothing")
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int, 0o600, name)
            let text = try String(contentsOf: url)
            XCTAssertTrue(text.contains("--source \(name)"), name)
            XCTAssertTrue(try integration.remove(hookPath: hook), name)
            XCTAssertEqual(integration.status(hookPath: hook), .notInstalled, name)
            if integration.id == .grok {
                XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "Grok's file is wholly ours and is deleted")
            } else {
                XCTAssertFalse(try String(contentsOf: url).contains("codexwave-hook"), name)
            }
        }
    }

    func testStaleInstallLocationReportsUpdateAndIsReplaced() throws {
        let old = "/Volumes/Old/CodexWave.app/Contents/MacOS/codexwave-hook"
        for (integration, url) in integrations {
            let name = integration.id.rawValue
            // Write the old location directly: the policy refuses to install it.
            var stale = integration
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            switch stale {
            case is GrokIntegration: try GrokIntegration.editor.edit(nil, hookPath: old, install: true).write(to: url)
            case is CursorIntegration: try CursorIntegration.editor.edit(nil, hookPath: old, install: true).write(to: url)
            case is AntigravityIntegration: try AntigravityIntegration.editor.edit(nil, hookPath: old, install: true).write(to: url)
            case is CodexIntegration: try CodexIntegration.editor.edit(nil, hookPath: old, install: true).write(to: url)
            default: try ClaudeLifecycleHook.edit(nil, hookPath: old, install: true).write(to: url)
            }
            XCTAssertEqual(stale.status(hookPath: hook), .needsUpdate, name)
            XCTAssertTrue(try stale.install(hookPath: hook), name)
            XCTAssertEqual(stale.status(hookPath: hook), .installed, name)
            XCTAssertFalse(try String(contentsOf: url).contains("/Volumes/Old"), name)
            stale = integration
        }
    }

    func testDevelopmentBuildPathIsRefusedBeforeAnythingIsWritten() throws {
        for (integration, url) in integrations where integration.id != .claude {
            XCTAssertThrowsError(try integration.install(hookPath: "/Users/me/codexwave/.build/debug/codexwave-hook"), integration.id.rawValue) { error in
                guard case .developmentBuild? = error as? ManagedConfigError else { return XCTFail("\(error)") }
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), integration.id.rawValue)
        }
    }

    func testCorruptFilesAreReportedAndLeftUnchanged() throws {
        for (integration, url) in integrations {
            let name = integration.id.rawValue
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let corrupt = Data("{\"hooks\": [broken".utf8)
            try corrupt.write(to: url)
            guard case .conflict = integration.status(hookPath: hook) else { return XCTFail("\(name): corrupt JSON is a conflict") }
            XCTAssertThrowsError(try integration.install(hookPath: hook), name) { error in
                guard case .corrupt? = error as? ManagedConfigError else { return XCTFail("\(name): \(error)") }
            }
            XCTAssertEqual(try Data(contentsOf: url), corrupt, "\(name): the file is untouched")
            XCTAssertThrowsError(try integration.remove(hookPath: hook), name)
            XCTAssertEqual(try Data(contentsOf: url), corrupt, name)
        }
    }

    func testCodexLegacyNotifyStatusDistinguishesChainsFromOtherTools() {
        let codex = CodexIntegration()
        XCTAssertEqual(codex.legacyNotifyStatus(configText: nil, hookPath: hook), LegacyNotifyStatus.none)
        XCTAssertEqual(codex.legacyNotifyStatus(configText: "model = \"x\"\n[hooks.state]\n", hookPath: hook), LegacyNotifyStatus.none)
        XCTAssertEqual(codex.legacyNotifyStatus(configText: "notify = [\"\(hook)\"]\n", hookPath: hook), .ownedByCodexWave)
        XCTAssertEqual(codex.legacyNotifyStatus(configText: "notify = [\"terminal-notifier\", \"-message\", \"codexwave-hook\"]\n", hookPath: hook), .otherTool)
        XCTAssertEqual(codex.legacyNotifyStatus(configText: "notify = [\"/other/codexwave-hook\"]\n", hookPath: hook), .otherTool)
        XCTAssertEqual(codex.legacyNotifyStatus(configText: "notify = [\"terminal-notifier\"] # \(hook)\n", hookPath: hook), .otherTool, "a comment is not a chain")
        XCTAssertEqual(codex.legacyNotifyStatus(configText: "notify = [\"\(hook)\", \"extra\"]\n", hookPath: hook), .chainedByOtherTool)
        // The shape another tool wrote on a real Mac: our helper kept as JSON inside a TOML string, slashes escaped.
        let chained = """
        model = "gpt-5-codex"
        notify = [
          "/Users/me/.codex/computer-use/Codex Computer Use.app/Contents/SharedSupport/SkyComputerUseClient.app/Contents/MacOS/SkyComputerUseClient",
          "turn-ended",
          "--previous-notify",
          "[\\"\\\\/Applications\\\\/CodexWave.app\\\\/Contents\\\\/MacOS\\\\/codexwave-hook\\"]"
        ]

        [hooks.state]
        """
        XCTAssertEqual(codex.legacyNotifyStatus(configText: chained, hookPath: hook), .chainedByOtherTool)
        XCTAssertEqual(CodexNotifyHook.status(configText: chained, hookPath: hook), .otherNotify, "the existing status is unchanged")
        XCTAssertEqual(CodexNotifyHook.removingInstall(from: chained, hookPath: hook), chained, "a chain is only unwound by the tool that built it")
        XCTAssertEqual(codex.legacyNotifyStatus(configText: "notify = [\"/Volumes/Old/CodexWave.app/Contents/MacOS/codexwave-hook\", \"x\"]\n", hookPath: hook),
                       .chainedByOtherTool, "an older install location still counts as a mention")
        XCTAssertEqual(codex.legacyNotifyStatus(configText: "\"notify\" = [\"x\"]\n", hookPath: hook), .otherTool, "unsupported syntax is never claimed")
    }
}
