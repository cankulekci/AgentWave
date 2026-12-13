import XCTest
import Foundation
import CodexWaveCore

/// Install, status and removal of the whole-file plugin integrations, plus
/// template shape checks (marker, stdin delivery, verified event names).
final class PluginBridgeTests: XCTestCase {
    private let hookPath = "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"
    private let otherHookPath = "/Applications/CodexWave-v2.app/Contents/MacOS/codexwave-hook"

    private func temporaryRoot() -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("CodexWavePluginTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private struct Fixture {
        let integration: any HookIntegration
        /// The file whose contents a foreign tool might occupy.
        let primaryFile: URL
        /// Every file the integration writes.
        let files: [URL]
    }

    private func fixtures(in root: URL) -> [Fixture] {
        let pi = PiIntegration(url: root.appendingPathComponent("pi/extensions/codexwave.ts"))
        let omp = OMPIntegration(url: root.appendingPathComponent("omp/agent/extensions/codexwave.ts"))
        let opencode = OpenCodeIntegration(url: root.appendingPathComponent("opencode/plugins/codexwave.ts"))
        let hermes = HermesIntegration(directory: root.appendingPathComponent("hermes/plugins/codexwave", isDirectory: true))
        let paseo = PaseoIntegration(directory: root.appendingPathComponent("paseo/plugins/codexwave", isDirectory: true))
        return [
            Fixture(integration: pi, primaryFile: pi.url, files: [pi.url]),
            Fixture(integration: omp, primaryFile: omp.url, files: [omp.url]),
            Fixture(integration: opencode, primaryFile: opencode.url, files: [opencode.url]),
            Fixture(integration: hermes, primaryFile: hermes.sourceURL, files: [hermes.sourceURL, hermes.manifestURL]),
            Fixture(integration: paseo, primaryFile: paseo.sourceURL, files: [paseo.sourceURL, paseo.manifestURL])
        ]
    }

    func testRegistryListsEveryPluginIntegrationOnce() {
        XCTAssertEqual(PluginIntegrations.all.map(\.id), [.pi, .omp, .opencode, .hermes, .paseo])
        for integration in PluginIntegrations.all {
            XCTAssertTrue(integration.configurationDescription.hasPrefix("~/"), integration.id.rawValue)
            XCTAssertFalse(integration.setupNote.isEmpty, integration.id.rawValue)
        }
    }

    func testInstallStatusUpdateAndExactRemoval() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default

        for fixture in fixtures(in: root) {
            let name = fixture.integration.id.rawValue
            XCTAssertEqual(fixture.integration.status(hookPath: hookPath), .notInstalled, name)
            XCTAssertFalse(try fixture.integration.remove(hookPath: hookPath), "\(name): nothing to remove")

            XCTAssertTrue(try fixture.integration.install(hookPath: hookPath), name)
            XCTAssertEqual(fixture.integration.status(hookPath: hookPath), .installed, name)
            for file in fixture.files {
                XCTAssertTrue(fm.fileExists(atPath: file.path), "\(name): \(file.lastPathComponent)")
                let permissions = try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
                XCTAssertEqual(permissions, 0o600, "\(name): \(file.lastPathComponent) is private")
            }
            XCTAssertFalse(try fixture.integration.install(hookPath: hookPath), "\(name): already current")

            XCTAssertEqual(fixture.integration.status(hookPath: otherHookPath), .needsUpdate, name)
            XCTAssertTrue(try fixture.integration.install(hookPath: otherHookPath), "\(name): update rewrites")
            XCTAssertEqual(fixture.integration.status(hookPath: otherHookPath), .installed, name)
            XCTAssertEqual(fixture.integration.status(hookPath: hookPath), .needsUpdate, name)

            XCTAssertTrue(try fixture.integration.remove(hookPath: otherHookPath), name)
            for file in fixture.files {
                XCTAssertFalse(fm.fileExists(atPath: file.path), "\(name): \(file.lastPathComponent) removed")
            }
            XCTAssertEqual(fixture.integration.status(hookPath: hookPath), .notInstalled, name)
        }
    }

    func testForeignFileIsReportedAndNeverModified() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default

        for fixture in fixtures(in: root) {
            let name = fixture.integration.id.rawValue
            let foreign = "export default function () {}\n"
            try fm.createDirectory(at: fixture.primaryFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try foreign.write(to: fixture.primaryFile, atomically: true, encoding: .utf8)

            guard case .conflict = fixture.integration.status(hookPath: hookPath) else {
                return XCTFail("\(name): a foreign file must be a conflict")
            }
            XCTAssertThrowsError(try fixture.integration.install(hookPath: hookPath), name) { error in
                guard case ManagedConfigError.conflict = error as? ManagedConfigError ?? .concurrentEdit else {
                    return XCTFail("\(name): \(error)")
                }
            }
            XCTAssertThrowsError(try fixture.integration.remove(hookPath: hookPath), name)
            XCTAssertEqual(try String(contentsOf: fixture.primaryFile, encoding: .utf8), foreign, "\(name): left unchanged")
            for file in fixture.files where file != fixture.primaryFile {
                XCTAssertFalse(fm.fileExists(atPath: file.path), "\(name): no partial install next to a foreign file")
            }
        }
    }

    func testPaseoManifestOwnershipIsThePluginID() throws {
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paseo = PaseoIntegration(directory: root.appendingPathComponent("plugins/codexwave", isDirectory: true))
        try FileManager.default.createDirectory(at: paseo.directory, withIntermediateDirectories: true)
        try "{ \"id\": \"review\" }\n".write(to: paseo.manifestURL, atomically: true, encoding: .utf8)
        guard case .conflict = paseo.status(hookPath: hookPath) else { return XCTFail("another plugin's manifest") }
        XCTAssertThrowsError(try paseo.install(hookPath: hookPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: paseo.sourceURL.path))

        let manifest = PaseoPluginTemplate.manifest()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(manifest.utf8)) as? [String: Any])
        XCTAssertEqual(object["id"] as? String, "codexwave")
        XCTAssertEqual((object["requirements"] as? [String: Any])?["paseo"] as? String, ">=0.8.0")
        XCTAssertEqual(Set(object.keys), ["id", "description", "requirements"], "the manifest schema is strict")
    }

    // MARK: Templates

    private func assertCommonShape(_ source: String, integration: String, marker: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(source.hasPrefix(marker + "\n"), "\(integration): marker is the first line", file: file, line: line)
        XCTAssertTrue(source.contains("\"event\", \"--source\", \"\(integration)\"") || source.contains("\"event\", \"--source\", INTEGRATION"),
                      "\(integration): stdin invocation", file: file, line: line)
        XCTAssertTrue(source.contains("\(integration)\""), "\(integration): declares its source", file: file, line: line)
        XCTAssertFalse(source.contains("[JSON.stringify") || source.contains("[payload]") || source.contains("json.dumps(payload)]"),
                       "\(integration): never passes the payload as an argument", file: file, line: line)
        XCTAssertFalse(source.contains("last-assistant-message"), integration, file: file, line: line)
        XCTAssertFalse(source.contains("\"prompt\"") || source.contains("prompt:"), "\(integration): no prompt fields", file: file, line: line)
        XCTAssertFalse(source.contains("transcript"), "\(integration): no transcript paths", file: file, line: line)
        XCTAssertTrue(source.contains("\"schema\": 2") || source.contains("schema: 2"), "\(integration): schema 2", file: file, line: line)
        XCTAssertTrue(source.contains("Codex \\\"Wave\\\".app"), "\(integration): hook path is a quoted literal", file: file, line: line)
    }

    private let quotedHookPath = "/Applications/Codex \"Wave\".app/Contents/MacOS/codexwave-hook"

    func testPiTemplate() {
        let source = PiIntegration.source(hookPath: quotedHookPath)
        assertCommonShape(source, integration: "pi", marker: PiPluginTemplate.marker)
        XCTAssertEqual(PiPluginTemplate.marker, "// CodexWave Pi lifecycle bridge — managed file, version 2")
        XCTAssertTrue(source.contains("@earendil-works/pi-coding-agent"))
        XCTAssertTrue(source.contains("child.stdin?.end(JSON.stringify(payload))"))
        for event in ["agent_start", "agent_before_settle", "agent_settled", "session_start", "session_shutdown", "ui_prompt_start", "ui_prompt_end"] {
            XCTAssertTrue(source.contains("pi.on(\"\(event)\""), event)
        }
        XCTAssertTrue(source.contains("event.outcome === \"error\""))
        XCTAssertTrue(source.contains("event.outcome === \"aborted\""))
        XCTAssertTrue(source.contains("getSessionId()"))
        XCTAssertTrue(source.contains("`${process.pid}:${startTimestamp}`"))
        XCTAssertTrue(source.contains("shutdown: true"))
        XCTAssertEqual(PiLifecycleHook.source(hookPath: quotedHookPath), source, "the compatibility wrapper renders the same file")
    }

    func testOMPTemplate() {
        let source = OMPIntegration.source(hookPath: quotedHookPath)
        assertCommonShape(source, integration: "omp", marker: OMPPluginTemplate.marker)
        XCTAssertEqual(OMPPluginTemplate.marker, "// CodexWave OMP lifecycle bridge — managed file, version 1")
        XCTAssertTrue(source.contains("@oh-my-pi/pi-coding-agent"))
        for event in ["agent_start", "agent_end", "session_start", "session_switch", "session_shutdown", "tool_approval_requested", "tool_approval_resolved"] {
            XCTAssertTrue(source.contains("pi.on(\"\(event)\""), event)
        }
        XCTAssertTrue(source.contains("event.willContinue === true"))
        XCTAssertTrue(source.contains("\"finishing\""))
        XCTAssertTrue(source.contains("stopReason === \"error\""))
        XCTAssertTrue(source.contains("stopReason === \"aborted\""))
        XCTAssertTrue(source.contains("request_id: event.toolCallId"))
        XCTAssertTrue(source.contains("ctx.agent?.kind === \"sub\""))
    }

    func testOpenCodeTemplate() {
        let source = OpenCodeIntegration.source(hookPath: quotedHookPath)
        assertCommonShape(source, integration: "opencode", marker: OpenCodePluginTemplate.marker)
        XCTAssertEqual(OpenCodePluginTemplate.marker, "// CodexWave OpenCode lifecycle bridge — managed file, version 1")
        XCTAssertTrue(source.contains("export const CodexWavePlugin: PluginV1"))
        XCTAssertTrue(source.contains("export default {"))
        XCTAssertTrue(source.contains("id: \"codexwave\""))
        XCTAssertTrue(source.contains("async setup(ctx"))
        XCTAssertTrue(source.contains("ctx.event.subscribe({ signal: controller.signal })"))
        XCTAssertTrue(source.contains("ctx.session?.active?.()"), "snapshot of running sessions on setup")
        for event in ["session.created", "session.updated", "session.idle", "session.error", "session.deleted",
                      "permission.asked", "permission.updated", "permission.replied",
                      "session.status", "session.execution.started", "session.execution.failed", "session.execution.interrupted"] {
            XCTAssertTrue(source.contains("case \"\(event)\""), event)
        }
        XCTAssertFalse(source.contains("import { Plugin }"), "only type imports, so either SDK generation loads the file")
    }

    func testHermesTemplateCompilesAndRegistersVerifiedHooks() throws {
        let source = HermesIntegration.source(hookPath: quotedHookPath)
        assertCommonShape(source, integration: "hermes", marker: HermesPluginTemplate.marker)
        XCTAssertEqual(HermesPluginTemplate.marker, "# CodexWave Hermes lifecycle bridge — managed file, version 2")
        XCTAssertEqual(HermesPluginTemplate.legacyMarkers, ["# CodexWave Hermes lifecycle bridge — managed file, version 1"])
        XCTAssertTrue(source.contains("[HOOK, \"event\", \"--source\", INTEGRATION]"))
        XCTAssertTrue(source.contains("input=json.dumps(payload).encode(\"utf-8\")"))
        XCTAssertTrue(source.contains("def register(ctx):"))
        for hook in ["pre_llm_call", "pre_approval_request", "post_approval_response", "on_session_end",
                     "on_session_finalize", "on_session_reset", "subagent_start", "subagent_stop"] {
            XCTAssertTrue(source.contains("ctx.register_hook(\"\(hook)\""), hook)
        }
        XCTAssertFalse(source.contains("register_hook(\"api_request_error\""), "a retried API error is not a failure")
        XCTAssertTrue(source.contains("hashlib.sha256"), "approval ids never carry the command text")
        XCTAssertFalse(source.contains("\"command\": "), "the command is never placed in the payload")

        let manifest = HermesIntegration.manifest()
        XCTAssertTrue(manifest.hasPrefix(HermesPluginTemplate.marker + "\n"))
        XCTAssertTrue(manifest.contains("name: codexwave"))
        XCTAssertTrue(manifest.contains("- pre_llm_call"))

        try compileWithPython(source)
    }

    func testPaseoTemplate() {
        let source = PaseoIntegration.source(hookPath: quotedHookPath)
        assertCommonShape(source, integration: "paseo", marker: PaseoPluginTemplate.marker)
        XCTAssertTrue(source.contains("@getpaseo/plugin/server"))
        XCTAssertTrue(source.contains("export default function contribute(server: PluginServerContext)"))
        for event in ["agent.turn_started", "agent.turn_ended", "agent.permission_requested", "agent.permission_resolved", "agent.archived"] {
            XCTAssertTrue(source.contains("server.on(\"\(event)\""), event)
        }
        XCTAssertTrue(source.contains("onLoose(\"agent.closed\""), "agent.closed is newer than the published typings")
        XCTAssertTrue(source.contains("kind === \"canceled\" ? \"cancelled\""))
        XCTAssertTrue(source.contains("request_id: event.request?.id"))
        XCTAssertTrue(source.contains("request_id: event.requestId"))
        XCTAssertTrue(source.contains("turn: event.turnId"))
        XCTAssertTrue(source.contains("session: agent.id"))
        XCTAssertTrue(source.contains("parent: agent.parentAgentId"))
        XCTAssertFalse(source.contains("instance:"), "Paseo exposes no daemon instance id to plugins")
    }

    /// Writes every template to `CODEXWAVE_RENDER_TEMPLATES_DIR` for
    /// `scripts/check-plugin-templates.sh`; a no-op otherwise.
    func testRenderTemplatesForSyntaxCheck() throws {
        guard let output = ProcessInfo.processInfo.environment["CODEXWAVE_RENDER_TEMPLATES_DIR"], !output.isEmpty else { return }
        let directory = URL(fileURLWithPath: output, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let rendered: [(String, String)] = [
            ("pi.codexwave.ts", PiIntegration.source(hookPath: hookPath)),
            ("omp.codexwave.ts", OMPIntegration.source(hookPath: hookPath)),
            ("opencode.codexwave.ts", OpenCodeIntegration.source(hookPath: hookPath)),
            ("hermes.__init__.py", HermesIntegration.source(hookPath: hookPath)),
            ("hermes.plugin.yaml", HermesIntegration.manifest()),
            ("paseo.index.server.ts", PaseoIntegration.source(hookPath: hookPath)),
            ("paseo.paseo-plugin.json", PaseoIntegration.manifest())
        ]
        for (name, contents) in rendered {
            try contents.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
    }

    private func compileWithPython(_ source: String) throws {
        let candidates = ["/usr/bin/python3", "/opt/homebrew/bin/python3", "/usr/local/bin/python3"]
        guard let python = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw XCTSkip("python3 is not available")
        }
        let root = temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("__init__.py")
        try source.write(to: file, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: python)
        process.arguments = ["-m", "py_compile", file.path]
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = Pipe()
        try process.run()
        process.waitUntilExit()
        let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertEqual(process.terminationStatus, 0, "py_compile: \(message)")
    }
}

final class GeneratedLiteralTests: XCTestCase {
    /// Python keeps the backslash in `\/`; a JSON-style escaped path is unreachable there.
    func testHelperPathLiteralsAreValidInPythonAndJavaScript() {
        let path = "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"
        XCTAssertEqual(ManagedWholeFile.pythonStringLiteral(path), "\"\(path)\"")
        XCTAssertEqual(ManagedWholeFile.javascriptStringLiteral("/a \"b\"/c"), #""/a \"b\"/c""#)
        let hermes = HermesPluginTemplate.source(hookPath: path)
        XCTAssertTrue(hermes.contains("HOOK = \"\(path)\""))
        XCTAssertFalse(hermes.contains("\\/"))
        XCTAssertTrue(hermes.contains("daemon=False"), "a one-shot run must not drop its final event")
    }
}
