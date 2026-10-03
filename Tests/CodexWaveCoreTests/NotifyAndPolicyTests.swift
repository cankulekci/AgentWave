import XCTest
import CodexWaveCore

final class NotifyAndPolicyTests: XCTestCase {
    func testParsesKebabCaseTurnComplete() {
        let json = """
        {"type":"agent-turn-complete","cwd":"/Users/me/ckprojects/codexwave","last-assistant-message":"Done."}
        """
        let event = CodexNotifyEvent.parse(json: json)
        XCTAssertEqual(event?.kind, .success)
        XCTAssertEqual(event?.project, "codexwave")
        XCTAssertEqual(event?.summary, "Codex · codexwave")
    }

    func testApprovalAndFailureTypes() {
        XCTAssertEqual(SignalKind.fromNotifyType("approval-requested"), .approval)
        XCTAssertEqual(SignalKind.fromNotifyType("agent-turn-failed"), .failure)
        XCTAssertEqual(SignalKind.fromNotifyType("weird-error-thing"), .failure)
        XCTAssertEqual(SignalKind.fromNotifyType("codexwave-agent-start"), .running)
        XCTAssertEqual(SignalKind.fromNotifyType("codexwave-agent-settled"), .ended)
        XCTAssertEqual(SignalKind.fromNotifyType("codexwave-session-shutdown"), .ended)
        XCTAssertNil(SignalKind.fromNotifyType("unknown"))
    }

    func testParsesPiLifecycleMetadata() {
        let event = CodexNotifyEvent.parse(json: """
        {"type":"codexwave-agent-start","agent":"pi","pid":4242,"cwd":"/Users/me/private/project"}
        """)

        XCTAssertEqual(event?.agent, .pi)
        XCTAssertEqual(event?.processID, 4242)
        XCTAssertEqual(event?.project, "project")
        XCTAssertEqual(event?.kind, .running)
        XCTAssertEqual(event?.summary, "Pi · project")
        XCTAssertEqual(event?.isLifecycleSignal, true)
    }

    func testRejectsPiLifecycleWithoutProcessID() {
        XCTAssertNil(CodexNotifyEvent.parse(json: """
        {"type":"codexwave-agent-start","agent":"pi","cwd":"/Users/me/project"}
        """))
    }

    func testRejectsEmptyJSON() {
        XCTAssertNil(CodexNotifyEvent.parse(json: "{}"))
        XCTAssertNil(CodexNotifyEvent.parse(json: "not json"))
    }

    func testHistoryMatchesTheThreeVisibleRecentRecords() {
        let records = (0..<8).map { i in
            CompletionRecord(kind: .success, source: .process, detail: "\(i)")
        }
        var history: [CompletionRecord] = []
        for record in records {
            history = CompletionHistory.appending(record, to: history)
        }
        XCTAssertEqual(history.count, 3)
        XCTAssertEqual(history.first?.detail, "7")
    }

    func testPersistedNotificationSanitizerIsVersionedAndScrubsLegacyDetails() {
        let pi = CompletionRecord(kind: .success, source: .notify, detail: "Pi · codexwave")
        let codex = CompletionRecord(kind: .success, source: .notify, detail: "Codex notification")
        let legacy = CompletionRecord(
            kind: .success,
            source: .notify,
            detail: "assistant response that must not remain in history"
        )

        XCTAssertEqual(
            CompletionHistory.sanitizingPersistedNotification(
                pi,
                schemaVersion: CompletionHistory.persistenceSchemaVersion
            ),
            pi
        )
        XCTAssertEqual(
            CompletionHistory.sanitizingPersistedNotification(
                codex,
                schemaVersion: CompletionHistory.persistenceSchemaVersion
            ),
            codex
        )
        XCTAssertEqual(
            CompletionHistory.sanitizingPersistedNotification(
                legacy,
                schemaVersion: CompletionHistory.persistenceSchemaVersion
            ).detail,
            "Agent notification"
        )
        XCTAssertEqual(
            CompletionHistory.sanitizingPersistedNotification(
                pi,
                schemaVersion: nil
            ).detail,
            "Agent notification"
        )
    }

    func testDebounceIgnoresProcessExitAfterNotify() {
        let notify = Date()
        XCTAssertTrue(CompletionDebounce.shouldIgnoreProcessExit(lastNotify: notify, now: notify.addingTimeInterval(1)))
        XCTAssertFalse(CompletionDebounce.shouldIgnoreProcessExit(lastNotify: notify, now: notify.addingTimeInterval(4)))
        XCTAssertFalse(CompletionDebounce.shouldIgnoreProcessExit(lastNotify: nil, now: Date()))
    }

    func testFocusSilencesFeedbackOnlyWhenRespected() {
        XCTAssertTrue(FeedbackPolicy.silenceHapticsAndSound(respectFocus: true, focusActive: true))
        XCTAssertFalse(FeedbackPolicy.silenceHapticsAndSound(respectFocus: true, focusActive: false))
        XCTAssertFalse(FeedbackPolicy.silenceHapticsAndSound(respectFocus: false, focusActive: true))
    }

    func testSilencedIntensityIsCapped() {
        XCTAssertEqual(FeedbackPolicy.effectiveIntensity(base: 1, silenced: true), 0.55, accuracy: 0.001)
        XCTAssertEqual(FeedbackPolicy.effectiveIntensity(base: 1, silenced: false), 1, accuracy: 0.001)
        XCTAssertEqual(IntensitySetting.clamp(0.01), IntensitySetting.minimum)
    }

    func testHookInstallWritesNotifyLine() throws {
        let installed = try CodexNotifyHook.applyingInstall(
            to: nil,
            hookPath: "/Applications/CodexWave.app/Contents/MacOS/codexwave-hook"
        )
        XCTAssertTrue(installed.contains("codexwave-hook"))
        XCTAssertEqual(CodexNotifyHook.status(configText: installed), .installed)
        XCTAssertEqual(CodexNotifyHook.status(configText: nil), .missingConfig)
        XCTAssertEqual(CodexNotifyHook.status(configText: "model = \"x\"\n"), .notInstalled)
        XCTAssertEqual(CodexNotifyHook.status(configText: "notify = [\"terminal-notifier\"]\n"), .otherNotify)
    }

    func testHookReplacesExistingNotify() throws {
        let original = "model = \"gpt\"\nnotify = [\"terminal-notifier\"]\n"
        let next = try CodexNotifyHook.applyingInstall(to: original, hookPath: "/tmp/codexwave-hook")
        XCTAssertTrue(next.contains("codexwave-hook"))
        XCTAssertFalse(next.contains("terminal-notifier"))
        XCTAssertTrue(next.contains("model = \"gpt\""))
    }

    func testHookHandlesMultilineNotifyAndCanRemoveIt() throws {
        let original = """
        model = "gpt"
        notify = [
          "terminal-notifier"
        ]
        approval_policy = "ask"
        """
        let installed = try CodexNotifyHook.applyingInstall(to: original, hookPath: "/tmp/codexwave-hook")
        XCTAssertTrue(installed.contains("codexwave-hook"))
        XCTAssertFalse(installed.contains("terminal-notifier"))
        XCTAssertTrue(installed.contains("approval_policy"))

        let removed = CodexNotifyHook.removingInstall(from: installed, hookPath: "/tmp/codexwave-hook")
        XCTAssertFalse(removed.contains("codexwave-hook"))
        XCTAssertTrue(removed.contains("approval_policy"))
    }

    func testHookRestorePreservesSettingsChangedAfterInstall() throws {
        let original = """
        model = "old-model"
        notify = [
          "terminal-notifier"
        ]
        approval_policy = "ask"
        """
        let previousNotify = try XCTUnwrap(CodexNotifyHook.notifyAssignment(in: original))
        let installed = try CodexNotifyHook.applyingInstall(to: original, hookPath: "/tmp/codexwave-hook")
        let changedWhileInstalled = installed
            .replacingOccurrences(of: "old-model", with: "new-model")
            .replacingOccurrences(of: "approval_policy = \"ask\"", with: "approval_policy = \"never\"")

        let restored = CodexNotifyHook.restoringInstall(in: changedWhileInstalled, from: previousNotify, hookPath: "/tmp/codexwave-hook")

        XCTAssertTrue(restored.contains("new-model"))
        XCTAssertTrue(restored.contains("approval_policy = \"never\""))
        XCTAssertTrue(restored.contains("terminal-notifier"))
        XCTAssertFalse(restored.contains("codexwave-hook"))
    }

    func testHookRestoreAcceptsLegacyFullConfigBackupWithoutReplacingCurrentConfig() {
        let legacyBackup = "model = \"old\"\nnotify = [\"terminal-notifier\"]\n"
        let current = "model = \"new\"\nnotify = [\"/tmp/codexwave-hook\"]\napproval_policy = \"never\"\n"

        let restored = CodexNotifyHook.restoringInstall(in: current, from: legacyBackup, hookPath: "/tmp/codexwave-hook")

        XCTAssertTrue(restored.contains("model = \"new\""))
        XCTAssertTrue(restored.contains("approval_policy = \"never\""))
        XCTAssertTrue(restored.contains("terminal-notifier"))
        XCTAssertFalse(restored.contains("model = \"old\""))
    }

    func testHookIgnoresBracketsInsideStringsAndComments() throws {
        let original = """
        notify = ["tool[with]brackets"] # unmatched comment bracket: [
        approval_policy = "never"
        """

        let installed = try CodexNotifyHook.applyingInstall(to: original, hookPath: "/tmp/codexwave-hook")

        XCTAssertTrue(installed.contains("codexwave-hook"))
        XCTAssertTrue(installed.contains("approval_policy = \"never\""))
    }

    func testHookInsertsRootAssignmentBeforeTablesAndLeavesNestedNotifyUntouched() throws {
        let original = """
        model = "gpt"

        [mcp_servers.demo]
        command = "demo"
        notify = ["nested-tool"]
        """
        XCTAssertEqual(CodexNotifyHook.status(configText: original), .notInstalled)

        let installed = try CodexNotifyHook.applyingInstall(to: original, hookPath: "/tmp/codexwave-hook")
        let rootHook = try XCTUnwrap(installed.range(of: "notify = [\"/tmp/codexwave-hook\"]"))
        let table = try XCTUnwrap(installed.range(of: "[mcp_servers.demo]"))

        XCTAssertLessThan(rootHook.lowerBound, table.lowerBound)
        XCTAssertTrue(installed.contains("notify = [\"nested-tool\"]"))
        XCTAssertEqual(CodexNotifyHook.status(configText: installed, hookPath: "/tmp/codexwave-hook"), .installed)
    }

    func testHookInsertionDoesNotSplitAnEarlierRootArray() throws {
        let original = """
        features = [
          ["one", "two"],
          ["three"]
        ]

        [mcp_servers.demo]
        command = "demo"
        """

        let installed = try CodexNotifyHook.applyingInstall(to: original, hookPath: "/tmp/codexwave-hook")
        let arrayEnd = try XCTUnwrap(installed.range(of: "[\"three\"]\n]"))
        let rootHook = try XCTUnwrap(installed.range(of: "notify = [\"/tmp/codexwave-hook\"]"))
        let table = try XCTUnwrap(installed.range(of: "[mcp_servers.demo]"))

        XCTAssertLessThan(arrayEnd.lowerBound, rootHook.lowerBound)
        XCTAssertLessThan(rootHook.lowerBound, table.lowerBound)
    }

    func testHookRefusesQuotedRootNotifyWithoutChangingText() {
        let original = "\"notify\" = [\"tool\"]\nmodel = \"gpt\"\n"
        XCTAssertEqual(CodexNotifyHook.status(configText: original), .otherNotify)

        XCTAssertThrowsError(try CodexNotifyHook.applyingInstall(to: original, hookPath: "/tmp/codexwave-hook")) { error in
            XCTAssertEqual(error as? HookEditError, .unsupportedNotifySyntax)
        }
        XCTAssertEqual(original, "\"notify\" = [\"tool\"]\nmodel = \"gpt\"\n")
    }

    func testHookRefusesUnterminatedRootNotifyArray() {
        let original = "notify = [\n  \"tool\"\napproval_policy = \"never\"\n"
        XCTAssertEqual(CodexNotifyHook.status(configText: original), .otherNotify)
        XCTAssertThrowsError(try CodexNotifyHook.applyingInstall(to: original, hookPath: "/tmp/codexwave-hook"))
    }

    func testHookInstallPlanRequiresLiveConfirmationAndBacksUpCurrentNotify() throws {
        let first = "notify = [\"first-tool\"]\nmodel = \"gpt\"\n"
        XCTAssertThrowsError(
            try CodexNotifyHook.installPlan(
                for: first,
                hookPath: "/tmp/codexwave-hook",
                replacingExisting: false
            )
        ) { error in
            XCTAssertEqual(error as? HookEditError, .replacementConfirmationRequired)
        }

        let changedBeforeConfirmation = "notify = [\"second-tool\"]\nmodel = \"gpt\"\n"
        let plan = try CodexNotifyHook.installPlan(
            for: changedBeforeConfirmation,
            hookPath: "/tmp/codexwave-hook",
            replacingExisting: true
        )

        XCTAssertEqual(plan.previousNotify, "notify = [\"second-tool\"]")
        XCTAssertTrue(plan.updatedConfig.contains("codexwave-hook"))
        XCTAssertFalse(plan.updatedConfig.contains("second-tool"))
    }

    func testSanitizedHookPayloadDropsMessageAndAbsolutePath() throws {
        let raw = """
        {"type":"agent-turn-complete","cwd":"/Users/me/secret/project","last-assistant-message":"private answer"}
        """
        let data = try XCTUnwrap(CodexNotifyHook.sanitizedPayloadData(from: raw))
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("project"))
        XCTAssertFalse(text.contains("private answer"))
        XCTAssertFalse(text.contains("/Users/me"))
    }

    func testSanitizedPiPayloadKeepsOnlyLifecycleMetadata() throws {
        let raw = """
        {"type":"codexwave-agent-start","agent":"pi","pid":4242,"cwd":"/Users/me/private/project","prompt":"secret"}
        """
        let data = try XCTUnwrap(CodexNotifyHook.sanitizedPayloadData(from: raw))
        let object = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )

        XCTAssertEqual(object["type"] as? String, "codexwave-agent-start")
        XCTAssertEqual(object["agent"] as? String, "pi")
        XCTAssertEqual((object["pid"] as? NSNumber)?.intValue, 4242)
        XCTAssertEqual(object["project"] as? String, "project")
        XCTAssertNil(object["prompt"])
        XCTAssertNil(object["cwd"])
    }
}
