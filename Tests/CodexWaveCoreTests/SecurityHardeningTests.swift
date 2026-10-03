import XCTest
import Darwin
@testable import CodexWaveCore

final class SecurityHardeningTests: XCTestCase {
    private let hook = "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"

    func testUnrelatedNotifyMentionsSurviveRemovalAndRestoration() throws {
        for assignment in [
            #"notify = ["terminal-notifier", "-message", "codexwave-hook"]"#,
            #"notify = ["terminal-notifier"] # codexwave-hook"#,
            #"notify = ["/other/codexwave-hook"]"#,
            #"notify = ["/Applications/CodexWave.app/Contents/MacOS/codexwave-hook", "extra"]"#
        ] {
            let config = assignment + "\nmodel = \"keep\"\n"
            XCTAssertEqual(CodexNotifyHook.status(configText: config, hookPath: hook), .otherNotify)
            XCTAssertEqual(CodexNotifyHook.removingInstall(from: config, hookPath: hook), config)
            XCTAssertEqual(CodexNotifyHook.restoringInstall(in: config, from: "notify = [\"previous\"]", hookPath: hook), config)
            XCTAssertThrowsError(try CodexNotifyHook.installPlan(for: config, hookPath: hook, replacingExisting: false))
        }
    }

    func testOwnedNotifySupportsCommentsLiteralStringsAndEscapedPaths() throws {
        let multiline = "notify = [\n # executable\n '\(hook)', # retained formatting\n]\nmodel = \"keep\"\n"
        XCTAssertEqual(CodexNotifyHook.status(configText: multiline, hookPath: hook), .installed)
        XCTAssertEqual(CodexNotifyHook.removingInstall(from: multiline, hookPath: hook), "model = \"keep\"\n")
        let path = "/tmp/a \"quote\" \\ slash/codexwave-hook"
        let config = try CodexNotifyHook.applyingInstall(to: nil, hookPath: path)
        XCTAssertEqual(CodexNotifyHook.status(configText: config, hookPath: path), .installed)
        let previous = #"notify = ["terminal-notifier", "-message", "codexwave-hook"]"#
        XCTAssertEqual(CodexNotifyHook.restoringInstall(in: config, from: previous, hookPath: path).trimmingCharacters(in: .newlines), previous)
    }

    func testRemovalDoesNotAlterMarkerTextOrSpacingInOtherSettings() throws {
        let unrelated = "description = \"# CodexWave — local completion signal hook\"\n\n\n\nmodel = \"keep\"\n"
        let config = try CodexNotifyHook.applyingInstall(to: unrelated, hookPath: hook)
        XCTAssertEqual(CodexNotifyHook.removingInstall(from: config, hookPath: hook), unrelated)
    }

    func testBoundedReaderRejectsOversizeSymlinksAndPipes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("input")
        try Data(repeating: 65, count: EventMailbox.maximumEventBytes).write(to: file)
        XCTAssertEqual(try EventMailbox.read(file).count, EventMailbox.maximumEventBytes)
        let writer = try FileHandle(forWritingTo: file)
        try writer.truncate(atOffset: 100_000_000)
        try writer.close()
        XCTAssertThrowsError(try EventMailbox.read(file))
        let reader = try FileHandle(forReadingFrom: file)
        defer { try? reader.close() }
        XCTAssertThrowsError(try EventMailbox.readInput(from: reader, limit: 128))
        XCTAssertLessThanOrEqual(try reader.offset(), 129)
        let link = directory.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        XCTAssertThrowsError(try EventMailbox.read(link))
        let fifo = directory.appendingPathComponent("fifo")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        XCTAssertThrowsError(try EventMailbox.read(fifo))
    }

    func testMailboxEvictsOldEventsAndKeepsUnrelatedFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let unrelated = directory.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: unrelated)
        let old = directory.appendingPathComponent("notify-old.json")
        let now = Date().timeIntervalSince1970
        for index in 0..<EventMailbox.maximumFiles {
            let url = index == 0 ? old : directory.appendingPathComponent("notify-\(index).json")
            let data = try JSONSerialization.data(withJSONObject: ["type": "agent-turn-complete", "occurred_at": now - Double(EventMailbox.maximumFiles - index)])
            try data.write(to: url)
        }
        XCTAssertTrue(try SignalEmitter.emit(json: #"{"type":"agent-turn-complete","cwd":"/project"}"#, directory: directory))
        XCTAssertEqual(try EventMailbox.files(in: directory).count, EventMailbox.maximumFiles)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertEqual(try String(contentsOf: unrelated), "keep")
        XCTAssertFalse(try SignalEmitter.emit(json: String(repeating: "x", count: EventMailbox.maximumInputBytes + 1), directory: directory))
    }
}
