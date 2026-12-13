import XCTest
@testable import CodexWaveCore

final class LegacyCommandMigrationTests: XCTestCase {
    func testOnlyCommandRecordsAreRemoved() {
        XCTAssertEqual(LegacyCommandMigration.enabledAgents(filtering: ["codex", "command", "pi"]), ["codex", "pi"])
        let profiles = ["command.success": SignalProfile(pattern: .wave), "codex.failure": SignalProfile(pattern: .wave),
                        "commander.success": SignalProfile(pattern: .wave)]
        XCTAssertEqual(Set(LegacyCommandMigration.profiles(filtering: profiles).keys), ["codex.failure", "commander.success"])
        let history = [
            CompletionRecord(kind: .success, source: .notify, detail: "Command · build"),
            CompletionRecord(kind: .failure, source: .notify, detail: "Command notification"),
            CompletionRecord(kind: .success, source: .notify, detail: "Codex · Command Center"),
        ]
        XCTAssertEqual(LegacyCommandMigration.history(filtering: history).map(\.detail), ["Codex · Command Center"])
    }

    func testHelperLinkRemovalRequiresCodexWaveTarget() {
        XCTAssertTrue(LegacyCommandMigration.shouldRemoveHelperLink(target: "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"))
        XCTAssertTrue(LegacyCommandMigration.shouldRemoveHelperLink(target: "/Users/me/Dev/.build/CodexWave.app/Contents/MacOS/codexwave-hook"))
        XCTAssertFalse(LegacyCommandMigration.shouldRemoveHelperLink(target: "/usr/local/bin/codexwave-other"))
        XCTAssertFalse(LegacyCommandMigration.shouldRemoveHelperLink(target: nil))
        XCTAssertTrue(LegacyCommandMigration.isRetiredStateFileName("active-command-42.json"))
        XCTAssertFalse(LegacyCommandMigration.isRetiredStateFileName("active-claude-42.json"))
    }

    func testRemoveHelperLinkLeavesUnrelatedFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let foreign = dir.appendingPathComponent("foreign")
        try "x".write(to: foreign, atomically: true, encoding: .utf8)
        LegacyCommandMigration.removeHelperLink(at: foreign)
        XCTAssertTrue(FileManager.default.fileExists(atPath: foreign.path))
        let link = dir.appendingPathComponent("codexwave")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook")
        LegacyCommandMigration.removeHelperLink(at: link)
        XCTAssertNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
    }
}
