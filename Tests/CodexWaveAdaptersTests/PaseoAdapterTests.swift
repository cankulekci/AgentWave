import CodexWaveCore
import CodexWaveTestSupport
import XCTest
@testable import CodexWaveAdapters

@MainActor
final class PaseoAdapterTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("codexwave-paseo-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeAdapter(running: Bool, clock: TestClock = TestClock()) -> (PaseoAdapter, FakeCommandRunner) {
        let runner = FakeCommandRunner { arguments in
            XCTAssertEqual(arguments, ["-x", "paseo"])
            return running ? CommandOutput(exitStatus: 0, text: "4242\n") : CommandOutput(exitStatus: 1, text: "")
        }
        let adapter = PaseoAdapter(configuration: .init(
            paseoDirectory: root.appendingPathComponent(".paseo"),
            pluginDirectory: root.appendingPathComponent(".paseo/plugins/codexwave"),
            runner: runner, clock: clock, interval: 1))
        return (adapter, runner)
    }

    func testNothingInstalled() async {
        let (adapter, runner) = makeAdapter(running: false)
        await assertProbe(adapter, .notInstalled)
        XCTAssertEqual(adapter.health, .notInstalled)
        XCTAssertTrue(runner.calls.isEmpty, "no process check without any Paseo footprint")
    }

    func testPaseoDirectoryWithoutPluginIsNotInstalled() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".paseo"), withIntermediateDirectories: true)
        let (adapter, runner) = makeAdapter(running: false)
        await assertProbe(adapter, .notInstalled)
        XCTAssertEqual(runner.calls.count, 1)
    }

    func testPluginDirectoryMeansInstalled() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".paseo/plugins/codexwave"), withIntermediateDirectories: true)
        let (adapter, runner) = makeAdapter(running: false)
        await assertProbe(adapter, .installed)
        XCTAssertEqual(runner.executablesUsed, [PaseoAdapter.pgrep])
    }

    func testRunningDaemonMeansConnected() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".paseo/plugins/codexwave"), withIntermediateDirectories: true)
        let clock = TestClock()
        let (adapter, _) = makeAdapter(running: true, clock: clock)
        let health = await adapter.probe()
        XCTAssertEqual(health, .connected(since: clock.now))
        await assertProbe(adapter, health, "the connection start is stable across probes")
    }

    func testStartKeepsProbingUntilStopped() async throws {
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".paseo/plugins/codexwave"), withIntermediateDirectories: true)
        let clock = TestClock()
        let (adapter, runner) = makeAdapter(running: true, clock: clock)
        let sink = AdapterSink(); sink.attach(adapter)
        adapter.start()
        adapter.start()
        try await eventually { runner.calls.count >= 3 }
        adapter.stop()
        XCTAssertTrue(adapter.health.isConnected)
        XCTAssertEqual(sink.healths.count, 1, "health only changes once")
        XCTAssertTrue(clock.sleeps.allSatisfy { $0 == 1 })
        let result = await adapter.perform(.pair(code: "x"))
        if case .success = result { XCTFail("pairing is not a Paseo action") }
    }
}
