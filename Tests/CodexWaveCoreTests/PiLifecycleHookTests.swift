import XCTest
import CodexWaveCore

final class PiLifecycleHookTests: XCTestCase {
    func testGeneratedExtensionUsesSettledLifecycleAndEscapesHookPath() {
        let source = PiLifecycleHook.source(
            hookPath: "/Applications/Codex \"Wave\".app/Contents/MacOS/codexwave-hook"
        )

        XCTAssertTrue(source.hasPrefix("// CodexWave Pi lifecycle bridge — managed file, version 2\n"))
        XCTAssertTrue(source.contains("pi.on(\"agent_start\""))
        XCTAssertTrue(source.contains("pi.on(\"agent_before_settle\""))
        XCTAssertTrue(source.contains("pi.on(\"agent_settled\""))
        XCTAssertTrue(source.contains("pi.on(\"session_shutdown\""))
        XCTAssertTrue(source.contains("execFile(HOOK, [\"event\", \"--source\", INTEGRATION]"), "the helper is invoked with the schema-2 source")
        XCTAssertTrue(source.contains("child.stdin?.end(JSON.stringify(payload))"), "the payload travels on stdin")
        XCTAssertFalse(source.contains("execFile(codexWaveHook, [payload]"), "the version-1 argv delivery is gone")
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

    func testVersionOneExtensionIsRecognizedAndUpdated() throws {
        let legacy = "// CodexWave Pi lifecycle bridge — managed file, version 1\nexport default function () {}\n"
        XCTAssertEqual(PiLifecycleHook.status(contents: legacy, hookPath: "/Applications/CodexWave.app/hook"), .needsUpdate)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CodexWaveTests-\(UUID().uuidString)", isDirectory: true)
        let url = root.appendingPathComponent("codexwave.ts")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try legacy.write(to: url, atomically: true, encoding: .utf8)
        XCTAssertTrue(try PiLifecycleHook.install(at: url, hookPath: "/Applications/CodexWave.app/hook"))
        XCTAssertEqual(PiLifecycleHook.status(contents: try String(contentsOf: url), hookPath: "/Applications/CodexWave.app/hook"), .installed)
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
            CodexNotifyHook.legacyActiveStateURL(agent: .pi, processID: 42)?.lastPathComponent,
            "active-pi-42.json"
        )
        XCTAssertNil(CodexNotifyHook.legacyActiveStateURL(agent: .codex, processID: 42))
        XCTAssertNil(CodexNotifyHook.legacyActiveStateURL(agent: .pi, processID: 0))
        XCTAssertTrue(CodexNotifyHook.isActiveStateFileName("active-pi-42.json"))
        XCTAssertFalse(CodexNotifyHook.isActiveStateFileName("../active-pi-42.json"))
        XCTAssertTrue(MarkerStore.isLegacyFileName("active-pi-42.json"))
        let key = SessionKey(integration: .pi, instance: "0123456789abcdef", session: "fedcba9876543210")
        let name = MarkerStore.fileName(for: key)
        XCTAssertTrue(name.hasPrefix("active-pi-"))
        XCTAssertEqual(name.count, "active-pi-".count + 16 + ".json".count)
        XCTAssertFalse(MarkerStore.isLegacyFileName(name))
        XCTAssertNotEqual(name, MarkerStore.fileName(for: SessionKey(integration: .pi, instance: key.instance, session: "0000000000000000")))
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
