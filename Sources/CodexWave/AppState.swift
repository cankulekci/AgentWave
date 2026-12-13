import Foundation
import SwiftUI
import Combine
import OSLog
import CodexWaveAdapters
import CodexWaveCore
import Darwin

@MainActor
final class AppState: ObservableObject {
    @Published var selectedPattern: AnimationPattern = .wave
    @Published var isWatching = true
    @Published var isAgentRunning = false
    @Published var lastCompletion: Date? = nil
    @Published var statusMessage: String = "Watching for agents..."
    @Published var lastRunSkipped: Bool = false
    @Published var lastKind: SignalKind? = nil
    @Published var ambientLightEnabled: Bool = true
    @Published var ambientLightThreshold: Float = SmartLightPolicy.defaultThreshold
    @Published var currentLux: Float = -1.0
    @Published var systemBacklightSuppressed = false
    @Published var hapticEnabled: Bool = true
    @Published var hapticDuration: Double = 3.0
    @Published var intensity: Float = IntensitySetting.default
    @Published var soundEnabled: Bool = false
    @Published var respectFocus: Bool = false
    @Published var runningGlowEnabled: Bool = false
    @Published var elapsedText: String = ""
    @Published var recent: [CompletionRecord] = []
    @Published var hookStatus: HookInstallStatus = .notInstalled
    @Published var hookMessage: String = ""
    @Published var hookCanRestorePrevious: Bool = false
    @Published var enabledIntegrationIDs: Set<String> = SettingsMigration.enabledIntegrations(legacyEnabledAgents: nil)
    @Published var activeAgentCounts: [IntegrationID: Int] = [:]

    @Published var sessions: [ActivitySession] = []
    @Published var lastDeliveryNote = "No signals yet."
    @Published var notificationStatus = "Not requested"
    @Published var notificationsEnabled = false
    @Published var groupCompletions = true
    @Published var silenceForegroundSound = false
    @Published var approvalReminders = false
    @Published var profiles: [String: SignalProfile] = [:]
    let tracker = ActivityTracker()
    let feedback = FeedbackCoordinator()
    let registry: IntegrationRegistry
    let hosts: HostAdapterCoordinator
    private var maintenanceTimer: Timer?
    private var lastReminders: [String: Date] = [:]

    let watcher = CodexProcessWatcher()
    let backlight = KeyboardBacklightController()
    let animator = AnimationEngine()

    private let logger = Logger(subsystem: "com.codexwave.CodexWave", category: "AppState")
    private let focus = FocusMonitor()
    private let notifyListener = NotifyListener()
    private var cancellables = Set<AnyCancellable>()
    private var runStartedAt: Date?
    private var ambientTimer: Timer?
    private var elapsedTimer: Timer?
    private var iconResetTimer: Timer?

    init() {
        registry = IntegrationRegistry(hookPath: Self.bundledHookPath, hookIntegrations: AppState.hookIntegrations)
        let registry = self.registry, tracker = self.tracker
        var enabledLookup: (IntegrationID) -> Bool = { _ in false }
        hosts = HostAdapterCoordinator(adapters: HostAdapterCoordinator.defaultAdapters(), tracker: tracker, registry: registry,
                                       isGoverned: { enabledLookup($0) })
        animator.controller = backlight
        animator.mayStartLight = { [weak self] in
            guard let self else { return false }
            await self.updateAmbientLightReading(resumeWave: false)
            return self.shouldPlayAnimation(lux: self.currentLux)
        }
        feedback.animator = animator
        feedback.backlight = backlight
        feedback.isIntegrationEnabled = { [weak self] in self?.isEnabled($0) ?? false }
        feedback.isFocused = { [weak self] in self?.isSilenced ?? false }
        feedback.onIdle = { [weak self] in self?.resumeRunningWaveIfNeeded() }
        feedback.onRecord = { [weak self] in self?.record($0) }
        feedback.onStatus = { [weak self] kind, title, note, lux in
            guard let self else { return }
            self.lastKind = kind
            self.lastCompletion = Date()
            self.lastDeliveryNote = note
            self.currentLux = lux
            self.lastRunSkipped = note.contains("Keyboard signal skipped")
            self.statusMessage = title
            if kind == .success || kind == .ended { self.scheduleIconReset(for: kind) }
        }
        tracker.onChange = { [weak self] sessions in
            self?.sessions = sessions
            self?.refreshCombinedActivity()
        }
        tracker.onOutcome = { [weak self] session, kind in
            self?.playOutcome(kind: kind, source: session.source, detail: session.title,
                              subject: session.title,
                              requiredIntegration: session.governingIntegration, ownerBundleID: session.ownerBundleID)
        }
        watcher.onSnapshot = { [weak self] snapshot in self?.tracker.apply(snapshot) }

        loadSettings()
        loadFeatureSettings()
        if respectFocus {
            focus.requestAuthorizationIfNeeded()
        }
        persist($selectedPattern.dropFirst().map(\.rawValue), key: "selectedPattern")
        persist($ambientLightEnabled.dropFirst(), key: "ambientLightEnabled")
        persist($ambientLightThreshold.dropFirst(), key: "ambientLightThreshold")
        persist($isWatching.dropFirst(), key: "isWatching")
        persist($hapticEnabled.dropFirst(), key: "hapticEnabled")
        persist($hapticDuration.dropFirst(), key: "hapticDuration")
        persist($intensity.dropFirst(), key: "intensity")
        persist($soundEnabled.dropFirst(), key: "soundEnabled")
        persist($respectFocus.dropFirst(), key: "respectFocus")
        persist($runningGlowEnabled.dropFirst(), key: "runningGlowEnabled")

        Publishers.CombineLatest($ambientLightEnabled, $ambientLightThreshold)
            .dropFirst()
            .sink { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.updateFeedbackSettings()
                    await self.updateAmbientLightReading()
                }
            }
            .store(in: &cancellables)

        $respectFocus
            .dropFirst()
            .sink { [weak self] enabled in
                if enabled {
                    self?.focus.requestAuthorizationIfNeeded()
                }
            }
            .store(in: &cancellables)

        $runningGlowEnabled
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.resumeRunningWaveIfNeeded()
                } else if self.animator.isLooping {
                    self.animator.cancel()
                }
            }
            .store(in: &cancellables)

        backlight.initialize()
        Task { [weak self] in
            await self?.updateAmbientLightReading()
        }
        startAmbientLightTimer()
        refreshHookStatus()
        registry.refreshAll()
        startMaintenance()
        Task { [weak self] in
            guard let self else { return }
            self.notificationStatus = await self.feedback.notifications.refreshStatus()
        }
        notifyListener.start { [weak self] event in
            self?.handleNotify(event)
        }

        applyEnabledAgentsToWatcher()
        enabledLookup = { [weak self] id in (self?.isWatching ?? false) && (self?.isEnabled(id) ?? false) }
        syncHosts()
        if isWatching {
            watcher.start()
        } else {
            statusMessage = "Paused"
        }
    }

    private func syncHosts() {
        hosts.sync(enabled: Set(enabledIntegrationIDs.compactMap(IntegrationID.init(rawValue:))), watching: isWatching)
    }

    var hapticSeconds: TimeInterval {
        hapticEnabled ? hapticDuration : 0
    }

    var isSilenced: Bool {
        FeedbackPolicy.silenceHapticsAndSound(
            respectFocus: respectFocus,
            focusActive: focus.isFocused
        )
    }

    var activeAgentSummary: String {
        if sessions.count == 1 { return sessions[0].title }
        return sessions.isEmpty ? "No active jobs" : "\(sessions.count) active jobs"
    }

    var hasAmbientReading: Bool {
        currentLux.isFinite && currentLux >= 0
    }

    var menuIcon: String {
        if !isWatching { return "pause.circle" }
        if sessions.contains(where: { $0.state == .waitingApproval }) { return "exclamationmark.triangle" }
        if sessions.contains(where: { $0.state == .waitingInput }) { return "questionmark.bubble" }
        if isAgentRunning { return "waveform" }
        switch lastKind {
        case .skipped: return "keyboard.badge.eye"
        case .approval: return "exclamationmark.triangle"
        case .input: return "questionmark.bubble"
        case .failure: return "xmark.circle"
        case .cancelled: return "minus.circle"
        case .success: return "checkmark.circle"
        case .ended: return "stop.circle"
        default: return "keyboard"
        }
    }

    var hookPath: String { Self.bundledHookPath }

    static var bundledHookPath: String {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/\(CodexNotifyHook.executableName)")
            .path
    }

    /// Every integration whose events arrive through the mailbox.
    static var hookIntegrations: [any HookIntegration] { HookConfigIntegrations.all + PluginIntegrations.all }

    func shouldPlayAnimation(lux: Float) -> Bool {
        SmartLightPolicy.shouldPlay(
            enabled: ambientLightEnabled,
            lux: lux,
            threshold: ambientLightThreshold,
            systemSuppressed: systemBacklightSuppressed
        )
    }

    var ambientLightWarning: String? {
        if systemBacklightSuppressed {
            return "Keyboard light paused by macOS. CodexWave will not override it."
        }
        guard ambientLightEnabled else {
            return "Bright-room protection is off. Keyboard effects can stay on in daylight."
        }
        guard currentLux.isFinite, currentLux >= 0 else {
            return "Ambient sensor unavailable. Keyboard effects are paused until a reading is available."
        }
        guard currentLux >= ambientLightThreshold else { return nil }
        return "Room too bright: \(Int(currentLux)) lux (limit \(Int(ambientLightThreshold))). Keyboard effects are paused, including tests and approvals."
    }

    func updateAmbientLightReading(resumeWave: Bool = true) async {
        let reading = await backlight.getAmbientLightLux()
        currentLux = reading.isFinite ? reading : -1
        systemBacklightSuppressed = backlight.isBacklightSuppressed()
        if !shouldPlayAnimation(lux: currentLux) {
            if animator.isAnimating {
                animator.cancel(turnOff: true, stopHaptics: false)
                logger.info("Keyboard light stopped by ambient protection (lux \(self.currentLux), threshold \(self.ambientLightThreshold), system suppressed \(self.systemBacklightSuppressed))")
            }
        } else if resumeWave, !animator.isAnimating {
            resumeRunningWaveIfNeeded()
        }
    }

    func startAmbientLightTimer(interval: TimeInterval = 1.0) {
        ambientTimer?.invalidate()
        ambientTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let owner = self else { return }
            Task { @MainActor in
                await owner.updateAmbientLightReading()
            }
        }
        ambientTimer?.tolerance = interval / 5
    }

    func toggleWatching() {
        isWatching.toggle()
        syncHosts()
        if isWatching {
            statusMessage = "Watching for agents..."
            watcher.start()
            notifyListener.restoreActiveEvents { [weak self] event in
                self?.handleNotify(event)
            }
        } else {
            feedback.clear()
            tracker.reset()
            lastReminders = [:]
            lastDeliveryNote = "Monitoring paused. Incoming events will not signal."
            watcher.stop()
            animator.cancel()
            isAgentRunning = false
            activeAgentCounts = [:]
            stopElapsedTimer()
            statusMessage = "Paused"
        }
    }

    func testAnimation() {
        logger.log("Test animation requested: \(self.selectedPattern.rawValue)")
        playOutcome(
            kind: .success,
            source: .test,
            detail: selectedPattern.displayName,
            subject: "Test"
        )
    }

    func isEnabled(_ integration: IntegrationID) -> Bool {
        enabledIntegrationIDs.contains(integration.rawValue)
    }

    func isAgentEnabled(_ agent: WatchedAgent) -> Bool { isEnabled(agent.integration) }

    func setIntegration(_ integration: IntegrationID, enabled: Bool) {
        if enabled {
            enabledIntegrationIDs.insert(integration.rawValue)
        } else {
            enabledIntegrationIDs.remove(integration.rawValue)
            tracker.disable(integration)
            feedback.remove(integration: integration)
        }
        UserDefaults.standard.set(Array(enabledIntegrationIDs).sorted(), forKey: SettingsMigration.enabledIntegrationsKey)
        applyEnabledAgentsToWatcher()
        syncHosts()
        refreshCombinedActivity()
        if enabled, isWatching {
            notifyListener.restoreActiveEvents { [weak self] event in
                self?.handleNotify(event)
            }
        }
    }

    func setAgent(_ agent: WatchedAgent, enabled: Bool) { setIntegration(agent.integration, enabled: enabled) }

    private func applyEnabledAgentsToWatcher() {
        watcher.updateEnabledAgents(Set(enabledIntegrationIDs.compactMap(WatchedAgent.init(rawValue:))))
    }

    func installHook(replacingExisting: Bool = false) {
        let url = CodexNotifyHook.defaultConfigURL
        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let configExists = fileManager.fileExists(atPath: url.path)
            let existing = configExists ? try String(contentsOf: url, encoding: .utf8) : nil
            let liveStatus = CodexNotifyHook.status(configText: existing, hookPath: hookPath)

            if liveStatus == .installed {
                hookMessage = "Codex hook is already installed."
                refreshHookStatus()
                return
            }

            // Validate and prepare the complete edit before touching either the
            // user's config or CodexWave's narrow restoration backup.
            let plan = try CodexNotifyHook.installPlan(
                for: existing,
                hookPath: hookPath,
                replacingExisting: replacingExisting
            )
            let backupURL = CodexNotifyHook.backupConfigURL
            if let previousNotify = plan.previousNotify {
                // Confirmation applies to the command that exists now, not to a
                // stale backup from an earlier installation.
                try writePrivate(previousNotify + "\n", to: backupURL)
            } else if fileManager.fileExists(atPath: backupURL.path) {
                try fileManager.removeItem(at: backupURL)
            }

            try writePrivate(plan.updatedConfig, to: url)
            hookMessage = fileManager.fileExists(atPath: CodexNotifyHook.backupConfigURL.path)
                ? "Codex hook installed. The previous notify command can be restored."
                : "Codex hook installed."
            logger.log("Installed Codex notify hook")
        } catch {
            hookMessage = "Could not update ~/.codex/config.toml: \(error.localizedDescription)"
            logger.error("Hook install failed: \(error.localizedDescription)")
        }
        refreshHookStatus()
    }

    func removeHook() {
        let url = CodexNotifyHook.defaultConfigURL
        let backup = CodexNotifyHook.backupConfigURL
        let fileManager = FileManager.default

        do {
            if fileManager.fileExists(atPath: backup.path),
               fileManager.fileExists(atPath: url.path) {
                let current = try String(contentsOf: url, encoding: .utf8)
                guard CodexNotifyHook.status(configText: current, hookPath: hookPath) == .installed else {
                    hookMessage = "The notify command has changed. It and the backup were left unchanged."
                    refreshHookStatus()
                    return
                }
                let previous = try String(contentsOf: backup, encoding: .utf8)
                let next = CodexNotifyHook.restoringInstall(in: current, from: previous, hookPath: hookPath)
                try writePrivate(next, to: url)
                try fileManager.removeItem(at: backup)
                hookMessage = "Previous notify configuration restored."
            } else if fileManager.fileExists(atPath: url.path) {
                let current = try String(contentsOf: url, encoding: .utf8)
                let next = CodexNotifyHook.removingInstall(from: current, hookPath: hookPath)
                try writePrivate(next, to: url)
                hookMessage = "Codex hook removed."
            }
            logger.log("Removed Codex notify hook")
        } catch {
            hookMessage = "Could not restore ~/.codex/config.toml: \(error.localizedDescription)"
            logger.error("Hook removal failed: \(error.localizedDescription)")
        }
        refreshHookStatus()
    }

    func refreshHookStatus() {
        let fileManager = FileManager.default
        let url = CodexNotifyHook.defaultConfigURL
        minimizeLegacyHookBackup()
        if fileManager.fileExists(atPath: url.path) {
            do {
                let text = try String(contentsOf: url, encoding: .utf8)
                hookStatus = CodexNotifyHook.status(configText: text, hookPath: hookPath)
            } catch {
                hookStatus = .notInstalled
                hookMessage = "Could not read ~/.codex/config.toml: \(error.localizedDescription)"
            }
        } else {
            hookStatus = .missingConfig
        }
        hookCanRestorePrevious = fileManager.fileExists(atPath: CodexNotifyHook.backupConfigURL.path)
    }

    private func minimizeLegacyHookBackup() {
        let url = CodexNotifyHook.backupConfigURL
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let legacy = try String(contentsOf: url, encoding: .utf8)
            guard let notify = CodexNotifyHook.notifyAssignment(in: legacy) else { return }
            let minimized = notify + "\n"
            if legacy != minimized {
                try writePrivate(minimized, to: url)
                logger.log("Minimized legacy hook backup to its notify assignment")
            }
        } catch {
            logger.error("Could not minimize hook backup: \(error.localizedDescription)")
        }
    }

    private func handleNotify(_ event: CodexNotifyEvent) {
        // A session inside a host is governed by the host's switch; direct sessions by the agent's.
        let governing = event.hostIntegration ?? event.integration
        guard isWatching, isEnabled(governing) else {
            lastDeliveryNote = isWatching ? "Event ignored: \(governing.displayName) is disabled." : "Event ignored: monitoring is paused."
            return
        }
        // Once the Codex hooks report turns, the legacy notify entry would only duplicate them.
        if event.schema == 1, event.integration == .codex, event.processID == nil,
           registry.statuses[.codex]?.isInstalled == true {
            lastDeliveryNote = "Legacy Codex notify event ignored: the Codex hooks are installed."
            return
        }
        if event.source == .notify, !event.replayed { registry.recordLiveEvent(event.integration) }
        tracker.receive(event)
    }

    private func refreshCombinedActivity() {
        activeAgentCounts = sessions.reduce(into: [:]) { $0[$1.governingIntegration, default: 0] += 1 }
        isAgentRunning = !sessions.isEmpty
        if sessions.isEmpty {
            runStartedAt = nil
            stopElapsedTimer()
            elapsedText = ""
            if animator.isLooping { animator.cancel() }
            if isWatching, lastKind == .running || lastKind == .approval {
                lastKind = nil
                statusMessage = "Watching for agents..."
            }
        } else {
            if runStartedAt == nil {
                runStartedAt = sessions.map(\.startedAt).min()
                startElapsedTimer()
            }
            updateRunningStatus()
            if runningGlowEnabled, shouldPlayAnimation(lux: currentLux), !feedback.isBusy, !animator.isAnimating,
               !sessions.contains(where: { $0.kind.isAttention }) {
                animator.playLoopingWave(intensity: liveIntensity(silenced: isSilenced))
            }
        }
    }

    func playOutcome(kind: SignalKind, source: SignalSource, detail: String,
                     subject: String, requiredIntegration: IntegrationID? = nil,
                     ownerBundleID: String? = nil, record: Bool = true) {
        updateFeedbackSettings()
        let profile = resolvedProfile(agent: requiredIntegration, kind: kind)
        feedback.submit(FeedbackRequest(kind: kind, source: source, subject: subject, detail: detail,
            integration: requiredIntegration, ownerBundleID: ownerBundleID, profile: profile,
            record: record))
    }

    private func resumeRunningWaveIfNeeded() {
        guard isWatching, isAgentRunning, !feedback.isBusy, !sessions.contains(where: { $0.kind.isAttention }) else { return }
        lastKind = .running
        updateRunningStatus()
        guard runningGlowEnabled, !animator.isAnimating, shouldPlayAnimation(lux: currentLux) else { return }
        animator.playLoopingWave(intensity: liveIntensity(silenced: isSilenced))
    }

    private func liveIntensity(silenced: Bool) -> Float {
        FeedbackPolicy.effectiveIntensity(base: intensity, silenced: silenced)
    }

    private func record(_ item: CompletionRecord) {
        recent = CompletionHistory.appending(item, to: recent)
        if let data = try? JSONEncoder().encode(recent) {
            UserDefaults.standard.set(data, forKey: "recentCompletions")
            UserDefaults.standard.set(
                CompletionHistory.persistenceSchemaVersion,
                forKey: "recentCompletionsSchemaVersion"
            )
        }
    }

    func clearHistory() {
        recent = []
        UserDefaults.standard.removeObject(forKey: "recentCompletions")
        UserDefaults.standard.removeObject(forKey: "recentCompletionsSchemaVersion")
    }

    private func startElapsedTimer() {
        stopElapsedTimer()
        updateElapsed()
        guard isAgentRunning else { return }
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let owner = self else { return }
            Task { @MainActor in
                owner.updateElapsed()
            }
        }
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    private func updateElapsed() {
        guard let runStartedAt else {
            elapsedText = ""
            return
        }
        let seconds = Int(Date().timeIntervalSince(runStartedAt))
        elapsedText = String(format: "%d:%02d", seconds / 60, seconds % 60)
        if isAgentRunning {
            updateRunningStatus()
        }
    }

    private func updateRunningStatus() {
        let waiting = sessions.filter { $0.state == .waitingApproval }.count
        let input = sessions.filter { $0.state == .waitingInput }.count
        if waiting > 0 {
            statusMessage = waiting == 1 ? "1 job needs approval" : "\(waiting) jobs need approval"
        } else if input > 0 {
            statusMessage = input == 1 ? "1 job needs input" : "\(input) jobs need input"
        } else {
            let suffix = elapsedText.isEmpty ? "" : " · \(elapsedText)"
            statusMessage = "\(activeAgentSummary) running\(suffix)"
        }
    }

    private func scheduleIconReset(for kind: SignalKind) {
        iconResetTimer?.invalidate()
        iconResetTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            guard let owner = self else { return }
            Task { @MainActor in
                guard owner.lastKind == kind, !owner.isAgentRunning else { return }
                owner.lastKind = nil
                if owner.isWatching {
                    owner.statusMessage = "Watching for agents..."
                }
            }
        }
    }

    private func loadSettings() {
        if let saved = UserDefaults.standard.string(forKey: "selectedPattern") {
            if let pattern = AnimationPattern(rawValue: saved) {
                selectedPattern = pattern
            } else if saved == "Breathing" {
                selectedPattern = .wave
                UserDefaults.standard.set(AnimationPattern.wave.rawValue, forKey: "selectedPattern")
            }
        }

        if UserDefaults.standard.object(forKey: "ambientLightEnabled") != nil {
            ambientLightEnabled = UserDefaults.standard.bool(forKey: "ambientLightEnabled")
        }
        if UserDefaults.standard.object(forKey: "ambientLightThreshold") != nil {
            let stored = UserDefaults.standard.float(forKey: "ambientLightThreshold")
            ambientLightThreshold = stored.isFinite ? min(2000, max(50, stored)) : SmartLightPolicy.defaultThreshold
        }
        if UserDefaults.standard.object(forKey: "isWatching") != nil {
            isWatching = UserDefaults.standard.bool(forKey: "isWatching")
        }
        if UserDefaults.standard.object(forKey: "hapticEnabled") != nil {
            hapticEnabled = UserDefaults.standard.bool(forKey: "hapticEnabled")
        }
        if UserDefaults.standard.object(forKey: "hapticDuration") != nil {
            hapticDuration = min(10, max(0.5, UserDefaults.standard.double(forKey: "hapticDuration")))
        }
        if UserDefaults.standard.object(forKey: "intensity") != nil {
            intensity = IntensitySetting.clamp(UserDefaults.standard.float(forKey: "intensity"))
        }
        if UserDefaults.standard.object(forKey: "soundEnabled") != nil {
            soundEnabled = UserDefaults.standard.bool(forKey: "soundEnabled")
        }
        if UserDefaults.standard.object(forKey: "respectFocus") != nil {
            respectFocus = UserDefaults.standard.bool(forKey: "respectFocus")
        }
        if UserDefaults.standard.object(forKey: "runningGlowEnabled") != nil {
            runningGlowEnabled = UserDefaults.standard.bool(forKey: "runningGlowEnabled")
        }
        if let data = UserDefaults.standard.data(forKey: "recentCompletions"),
           let decoded = try? JSONDecoder().decode([CompletionRecord].self, from: data) {
            let storedHistoryVersion = UserDefaults.standard.object(
                forKey: "recentCompletionsSchemaVersion"
            ) == nil
                ? nil
                : UserDefaults.standard.integer(forKey: "recentCompletionsSchemaVersion")
            recent = decoded.prefix(CompletionHistory.limit)
                .map {
                    CompletionHistory.sanitizingPersistedNotification(
                        $0,
                        schemaVersion: storedHistoryVersion
                    )
                }
            if let encoded = try? JSONEncoder().encode(recent) {
                UserDefaults.standard.set(encoded, forKey: "recentCompletions")
                UserDefaults.standard.set(
                    CompletionHistory.persistenceSchemaVersion,
                    forKey: "recentCompletionsSchemaVersion"
                )
            }
        }
        loadEnabledIntegrations()
        retireCommandIntegration()
    }

    /// Schema 2 moved `enabledAgents` to `enabledIntegrations`. The eight original
    /// agents keep their selection; newer integrations start off after an upgrade.
    private func loadEnabledIntegrations() {
        let defaults = UserDefaults.standard
        if defaults.integer(forKey: SettingsMigration.schemaVersionKey) >= SettingsMigration.schemaVersion,
           let saved = defaults.array(forKey: SettingsMigration.enabledIntegrationsKey) as? [String] {
            enabledIntegrationIDs = SettingsMigration.sanitizedEnabledIntegrations(saved)
            return
        }
        let legacy = defaults.array(forKey: SettingsMigration.legacyEnabledAgentsKey) as? [String]
        enabledIntegrationIDs = SettingsMigration.enabledIntegrations(legacyEnabledAgents: legacy)
        defaults.set(Array(enabledIntegrationIDs).sorted(), forKey: SettingsMigration.enabledIntegrationsKey)
        defaults.set(SettingsMigration.schemaVersion, forKey: SettingsMigration.schemaVersionKey)
        defaults.removeObject(forKey: SettingsMigration.legacyEnabledAgentsKey)
    }

    /// One-time cleanup for the removed terminal-command feature. Only
    /// CodexWave-owned records and links are touched.
    private func retireCommandIntegration() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "commandAgentAdded")
        let filteredHistory = LegacyCommandMigration.history(filtering: recent)
        if filteredHistory.count != recent.count {
            recent = filteredHistory
            if let encoded = try? JSONEncoder().encode(recent) { defaults.set(encoded, forKey: "recentCompletions") }
        }
        if let data = defaults.data(forKey: "signalProfiles"),
           let saved = try? JSONDecoder().decode([String: SignalProfile].self, from: data) {
            let filtered = LegacyCommandMigration.profiles(filtering: saved)
            if filtered.count != saved.count, let encoded = try? JSONEncoder().encode(filtered) {
                defaults.set(encoded, forKey: "signalProfiles")
            }
        }
        let link = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codexwave")
        LegacyCommandMigration.removeHelperLink(at: link)
        let mailbox = CodexNotifyHook.applicationSupportDirectory
        if let names = try? FileManager.default.contentsOfDirectory(atPath: mailbox.path) {
            for name in names where LegacyCommandMigration.isRetiredStateFileName(name) {
                try? FileManager.default.removeItem(at: mailbox.appendingPathComponent(name))
            }
        }
    }

    private func loadFeatureSettings() {
        let defaults = UserDefaults.standard
        for key in ["notificationsEnabled", "groupCompletions", "silenceForegroundSound", "approvalReminders"] {
            guard defaults.object(forKey: key) != nil else { continue }
            switch key {
            case "notificationsEnabled": notificationsEnabled = defaults.bool(forKey: key)
            case "groupCompletions": groupCompletions = defaults.bool(forKey: key)
            case "silenceForegroundSound": silenceForegroundSound = defaults.bool(forKey: key)
            default: approvalReminders = defaults.bool(forKey: key)
            }
        }
        if let data = defaults.data(forKey: "signalProfiles"),
           let saved = try? JSONDecoder().decode([String: SignalProfile].self, from: data) { profiles = saved }
        persist($notificationsEnabled.dropFirst(), key: "notificationsEnabled")
        persist($groupCompletions.dropFirst(), key: "groupCompletions")
        persist($silenceForegroundSound.dropFirst(), key: "silenceForegroundSound")
        persist($approvalReminders.dropFirst(), key: "approvalReminders")
        $notificationsEnabled.dropFirst().sink { [weak self] enabled in
            guard enabled else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.notificationStatus = await self.feedback.notifications.authorize()
            }
        }.store(in: &cancellables)
    }

    func resolvedProfile(agent: IntegrationID?, kind: SignalKind) -> SignalProfile {
        if let agent, let profile = profiles[SignalProfile.key(integration: agent, kind: kind)] { return profile }
        // Input requests are quieter than approvals by default; cancellations are subdued failures.
        let sound = kind == .input ? false : soundEnabled
        let level = kind == .cancelled ? intensity * 0.7 : intensity
        return SignalProfile(pattern: AnimationPattern.forSignal(kind, user: selectedPattern), sound: sound,
            hapticDuration: hapticSeconds * kind.hapticDurationFactor, intensity: level)
    }

    func saveProfile(_ profile: SignalProfile?, agent: IntegrationID, kind: SignalKind) {
        profiles[SignalProfile.key(integration: agent, kind: kind)] = profile
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: "signalProfiles") }
    }

    func previewProfile(agent: IntegrationID, kind: SignalKind) {
        playOutcome(kind: kind, source: .test, detail: "Profile preview",
                    subject: agent.displayName, requiredIntegration: agent)
    }

    private func updateFeedbackSettings() {
        feedback.groupCompletions = groupCompletions
        feedback.silenceForegroundSound = silenceForegroundSound
        feedback.notificationsEnabled = notificationsEnabled
        feedback.ambientEnabled = ambientLightEnabled
        feedback.ambientThreshold = ambientLightThreshold
    }

    private func startMaintenance() {
        maintenanceTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.isWatching else { return }
                self.notifyListener.restoreActiveEvents { [weak self] in self?.handleNotify($0) }
                self.tracker.prune()
                guard self.approvalReminders else { return }
                let now = Date()
                for session in self.sessions where session.reminderIsDue(at: now, interval: 60) {
                    guard self.lastReminders[session.id].map({ now.timeIntervalSince($0) < 60 }) != true else { continue }
                    self.lastReminders[session.id] = now
                    self.playOutcome(kind: .approval, source: .notify, detail: session.title,
                        subject: session.title, requiredIntegration: session.governingIntegration,
                        ownerBundleID: session.ownerBundleID, record: false)
                }
                self.lastReminders = self.lastReminders.filter { id, _ in self.sessions.contains { $0.id == id && $0.state == .waitingApproval } }
            }
        }
        maintenanceTimer?.tolerance = 0.5
    }

    func acknowledgeApproval(_ id: String) { tracker.acknowledge(id) }

    private func persist<T>(_ publisher: some Publisher<T, Never>, key: String) {
        publisher
            .sink { value in
                UserDefaults.standard.set(value, forKey: key)
            }
            .store(in: &cancellables)
    }

    private func writePrivate(_ text: String, to url: URL) throws {
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
