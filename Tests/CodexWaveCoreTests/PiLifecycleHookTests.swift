import XCTest
import CodexWaveCore

final class PiLifecycleHookTests: XCTestCase {
    func testGeneratedExtensionUsesSettledLifecycleAndEscapesHookPath() {
        let source = PiLifecycleHook.source(
            hookPath: "/Applications/Codex \"Wave\".app/Contents/MacOS/codexwave-hook"
        )

        XCTAssertTrue(source.contains("pi.on(\"agent_start\""))
        XCTAssertTrue(source.contains("pi.on(\"agent_settled\""))
        XCTAssertTrue(source.contains("pi.on(\"session_shutdown\""))
        XCTAssertTrue(source.contains("Codex \\\"Wave\\\".app"))
        XCTAssertFalse(source.contains("last-assistant-message"))
    }

    func testInstallUpdatesOnlyManagedExtensionAndRemoveIsExact() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("CodexWaveTests-\(UUID().uuidString)", isDirectory: true)
        let url = root.appendingPathComponent("extensions/codexwave.ts")
        defer { try? fileManager.removeItem(at: root) }

        XCTAssertEqual(
            PiLifecycleHook.status(contents: nil, hookPath: "/Applications/CodexWave.app/hook"),
            .notInstalled
        )
        XCTAssertTrue(try PiLifecycleHook.install(
            at: url,
            hookPath: "/Applications/CodexWave.app/hook",
            fileManager: fileManager
        ))

        let installed = try String(contentsOf: url, encoding: .utf8)
        XCTAssertEqual(
            PiLifecycleHook.status(contents: installed, hookPath: "/Applications/CodexWave.app/hook"),
            .installed
        )
        XCTAssertEqual(
            PiLifecycleHook.status(contents: installed, hookPath: "/Applications/CodexWave-v2.app/hook"),
            .needsUpdate
        )
        XCTAssertFalse(try PiLifecycleHook.install(
            at: url,
            hookPath: "/Applications/CodexWave.app/hook",
            fileManager: fileManager
        ))
        XCTAssertTrue(try PiLifecycleHook.remove(at: url, fileManager: fileManager))
        XCTAssertFalse(fileManager.fileExists(atPath: url.path))
    }

    func testInstallRefusesUnrelatedExistingExtension() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent("CodexWaveTests-\(UUID().uuidString)", isDirectory: true)
        let url = root.appendingPathComponent("codexwave.ts")
        defer { try? fileManager.removeItem(at: root) }

        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        try "export default function () {}\n".write(to: url, atomically: true, encoding: .utf8)

        XCTAssertEqual(
            PiLifecycleHook.status(contents: try String(contentsOf: url), hookPath: "/tmp/hook"),
            .conflict
        )
        XCTAssertThrowsError(
            try PiLifecycleHook.install(at: url, hookPath: "/tmp/hook", fileManager: fileManager)
        ) { error in
            XCTAssertEqual(error as? PiHookEditError, .existingFileNotManaged)
        }
        XCTAssertEqual(try String(contentsOf: url), "export default function () {}\n")
    }

    func testLifecycleStateFileNameIsConstrained() {
        XCTAssertEqual(
            CodexNotifyHook.activeStateURL(agent: .pi, processID: 42)?.lastPathComponent,
            "active-pi-42.json"
        )
        XCTAssertNil(CodexNotifyHook.activeStateURL(agent: .codex, processID: 42))
        XCTAssertNil(CodexNotifyHook.activeStateURL(agent: .pi, processID: 0))
        XCTAssertTrue(CodexNotifyHook.isActiveStateFileName("active-pi-42.json"))
        XCTAssertFalse(CodexNotifyHook.isActiveStateFileName("../active-pi-42.json"))
    }

    func testAliveInteractiveProcessDoesNotKeepASettledSessionActive() {
        let processStartIdentifier: UInt64 = 1_788_559_007_441_383
        XCTAssertTrue(LifecycleActivityPolicy.shouldRemainActive(
            agent: .pi,
            processID: 42,
            processAlive: true,
            stateFileExists: true,
            expectedProcessStartIdentifier: processStartIdentifier,
            currentProcessStartIdentifier: processStartIdentifier
        ))
        XCTAssertFalse(LifecycleActivityPolicy.shouldRemainActive(
            agent: .pi,
            processID: 42,
            processAlive: true,
            stateFileExists: false,
            expectedProcessStartIdentifier: processStartIdentifier,
            currentProcessStartIdentifier: processStartIdentifier
        ))
        XCTAssertFalse(LifecycleActivityPolicy.shouldRemainActive(
            agent: .pi,
            processID: 42,
            processAlive: false,
            stateFileExists: true,
            expectedProcessStartIdentifier: processStartIdentifier,
            currentProcessStartIdentifier: processStartIdentifier
        ))
        XCTAssertFalse(LifecycleActivityPolicy.shouldRemainActive(
            agent: .pi,
            processID: 42,
            processAlive: true,
            stateFileExists: true,
            expectedProcessStartIdentifier: processStartIdentifier,
            currentProcessStartIdentifier: processStartIdentifier + 1
        ))
    }

    func testLifecycleStatePayloadUsesHelperSuppliedProcessIdentity() throws {
        let incoming = try XCTUnwrap(CodexNotifyHook.sanitizedPayloadData(from: """
        {"type":"codexwave-agent-start","agent":"pi","pid":42,"process_start_usec":1}
        """))
        let state = try XCTUnwrap(CodexNotifyHook.lifecycleStatePayloadData(
            from: incoming,
            processStartIdentifier: 123_456
        ))
        let event = try XCTUnwrap(CodexNotifyEvent.parse(
            json: try XCTUnwrap(String(data: state, encoding: .utf8))
        ))

        XCTAssertEqual(event.processStartIdentifier, 123_456)
        XCTAssertNotEqual(event.processStartIdentifier, 1)
    }

    func testCurrentProcessHasStableBirthIdentity() throws {
        let first = try XCTUnwrap(ProcessIdentity.startIdentifier(processID: Int32(ProcessInfo.processInfo.processIdentifier)))
        let second = try XCTUnwrap(ProcessIdentity.startIdentifier(processID: Int32(ProcessInfo.processInfo.processIdentifier)))
        XCTAssertEqual(first, second)
        XCTAssertNil(ProcessIdentity.startIdentifier(processID: -1))
    }
}
