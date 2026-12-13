import XCTest
import CodexWaveAdapters
import CodexWaveCore
@testable import CodexWave

final class SetupGuideTests: XCTestCase {
    private func row(_ id: IntegrationID, enabled: Bool = true, status: InstallStatus? = nil, host: AdapterHealth? = nil,
                     live: Bool = false, development: Bool = false) -> IntegrationRow {
        IntegrationRow(id: id, enabled: enabled, status: status, connection: nil, liveVerifiedAt: live ? Date() : nil,
                       message: "", configuration: status == nil ? nil : "~/file", setupNote: nil, developmentBuild: development,
                       host: host.map { HostRowState(health: $0, supportsPairing: id == .t3code) })
    }

    func testEveryIntegrationHasStepsWrittenForUsers() {
        for id in IntegrationID.allCases {
            let steps = SetupGuide.steps(for: id)
            XCTAssertGreaterThanOrEqual(steps.count, 2, "\(id) needs real setup steps")
            XCTAssertTrue(steps.allSatisfy { $0.hasSuffix(".") || $0.hasSuffix(")") }, "\(id) steps are full sentences")
        }
    }

    func testStepsThatOnlyTheUserCanTakeAreSpelledOut() {
        let codex = SetupGuide.guidance(for: row(.codex, status: .installed))
        XCTAssertEqual(codex?.command, "/hooks")
        XCTAssertTrue(codex?.text.contains("trust") ?? false)
        XCTAssertEqual(SetupGuide.guidance(for: row(.hermes, status: .installed))?.command, "hermes plugins enable codexwave")
        XCTAssertEqual(SetupGuide.guidance(for: row(.paseo, status: .installed))?.command, "paseo plugin install ~/.paseo/plugins/codexwave")
        XCTAssertTrue(SetupGuide.guidance(for: row(.t3code, host: .installed))?.text.contains("pairing link") ?? false)
        XCTAssertTrue(SetupGuide.guidance(for: row(.orca, host: .connected(since: Date())))?.text.contains("repository") ?? false)
        XCTAssertTrue(SetupGuide.guidance(for: row(.agentOrchestrator, host: .installed))?.text.contains("Open the Agent Orchestrator app") ?? false)
    }

    func testStateDrivesTheNextStep() {
        XCTAssertEqual(SetupGuide.guidance(for: row(.claude, status: .notInstalled))?.text, "Press Install.")
        XCTAssertTrue(SetupGuide.guidance(for: row(.claude, status: .needsUpdate))?.text.hasPrefix("Press Update") ?? false)
        XCTAssertTrue(SetupGuide.guidance(for: row(.pi, status: .conflict("existing file")))?.isWarning ?? false)
        XCTAssertTrue(SetupGuide.guidance(for: row(.grok, status: .notInstalled, development: true))?.isWarning ?? false)
        XCTAssertTrue(SetupGuide.guidance(for: row(.claude, enabled: false, status: .installed))?.text.contains("Switch on") ?? false)
        XCTAssertNil(SetupGuide.guidance(for: row(.claude, status: .installed, live: true)), "nothing left to do once it works")
        XCTAssertTrue(SetupGuide.guidance(for: row(.t3code, host: .failed("x")))?.text.contains("pairing link") ?? false)
        XCTAssertTrue(SetupGuide.guidance(for: row(.superset, host: .notInstalled))?.text.contains("not installed") ?? false)
        XCTAssertNil(SetupGuide.guidance(for: row(.orca, host: .connecting)))
    }
}
