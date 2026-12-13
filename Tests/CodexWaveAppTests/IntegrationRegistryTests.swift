import XCTest
import CodexWaveCore
@testable import CodexWave

private final class FakeIntegration: HookIntegration, @unchecked Sendable {
    let id: IntegrationID
    let configurationDescription = "~/fake"
    let setupNote = "Reload the fake tool."
    var installed = false
    var failInstall = false
    init(id: IntegrationID) { self.id = id }
    func status(hookPath: String) -> InstallStatus { installed ? .installed : .notInstalled }
    func install(hookPath: String) throws -> Bool {
        if failInstall { throw ManagedConfigError.conflict("fake") }
        let changed = !installed
        installed = true
        return changed
    }
    func remove(hookPath: String) throws -> Bool {
        let changed = installed
        installed = false
        return changed
    }
}

final class IntegrationRegistryTests: XCTestCase {
    @MainActor
    func testInstallRemoveAndLiveVerificationAreTrackedPerIntegration() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "codexwave-registry-\(UUID().uuidString)"))
        let fake = FakeIntegration(id: .grok)
        let registry = IntegrationRegistry(hookPath: "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook",
                                           hookIntegrations: [fake], defaults: defaults)
        registry.refreshAll()
        XCTAssertEqual(registry.row(for: .grok, enabled: true).status, .notInstalled)
        XCTAssertNil(registry.row(for: .orca, enabled: false).status, "hosts without an adapter have no install status")
        registry.install(.grok)
        XCTAssertEqual(registry.statuses[.grok], .installed)
        XCTAssertTrue(registry.messages[.grok]?.contains("Reload the fake tool.") ?? false)
        XCTAssertNil(registry.row(for: .grok, enabled: true).liveVerifiedAt)
        registry.recordLiveEvent(.grok)
        XCTAssertNotNil(registry.row(for: .grok, enabled: true).liveVerifiedAt)
        XCTAssertTrue(registry.row(for: .grok, enabled: true).statusTitle.hasPrefix("Live verified"))
        let reloaded = IntegrationRegistry(hookPath: registry.hookPath, hookIntegrations: [fake], defaults: defaults)
        XCTAssertNotNil(reloaded.liveVerifiedAt[.grok], "live verification survives relaunch")
        registry.remove(.grok)
        XCTAssertEqual(registry.statuses[.grok], .notInstalled)
        fake.failInstall = true
        registry.install(.grok)
        XCTAssertTrue(registry.messages[.grok]?.hasPrefix("Could not install") ?? false)
    }

    @MainActor
    func testDevelopmentBuildPathIsFlagged() {
        let registry = IntegrationRegistry(hookPath: "/Users/me/.build/CodexWave.app/Contents/MacOS/codexwave-hook", hookIntegrations: [])
        XCTAssertTrue(registry.isDevelopmentBuild)
        XCTAssertTrue(registry.row(for: .claude, enabled: true).developmentBuild)
    }
}
