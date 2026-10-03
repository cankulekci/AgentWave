import Foundation
import SwiftUI
import Combine
import OSLog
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
    @Published var piHookStatus: PiHookInstallStatus = .notInstalled
    @Published var piHookMessage: String = ""
    @Published var enabledAgentIDs: Set<String> = Set(WatchedAgent.defaultEnabled.map(\.rawValue))
    @Published var activeAgentCounts: [WatchedAgent: Int] = [:]

    @Published var sessions: [ActivitySession] = []
    @Published var lastDeliveryNote = "No signals yet."
    @Published var claudeInstalled = false
    @Published var claudeMessage = ""
    @Published var cliMessage = ""
    @Published var notificationStatus = "Not requested"
    @Published var notificationsEnabled = false
    @Published var groupCompletions = true
    @Published var silenceForegroundSound = false
    @Published var approvalReminders = false
    @Published var profiles: [String: SignalProfile] = [:]
    let tracker = ActivityTracker()
    let feedback = FeedbackCoordinator()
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
        animator.controller = backlight
        animator.mayStartLight = { [weak self] in
            guard let self else { return false }
            await self.updateAmbientLightReading(resumeWave: false)
            return self.shouldPlayAnimation(lux: self.currentLux)
        }
        feedback.animator = animator
        feedback.backlight = backlight
        feedback.isAgentEnabled = { [weak self] in self?.isAgentEnabled($0) ?? false }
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
                              requiredAgent: session.agent, ownerBundleID: session.ownerBundleID)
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
        refreshPiHookStatus()
        refreshClaudeStatus()
        startMaintenance()
        Task { [weak self] in
            guard let self else { return }
            self.notificationStatus = await self.feedback.notifications.refreshStatus()
        }
        notifyListener.start { [weak self] event in
            self?.handleNotify(event)
        }

        applyEnabledAgentsToWatcher()
        if isWatching {
            watcher.start()
        } else {
            statusMessage = "Paused"
        }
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
        if sessions.contains(where: { $0.kind == .approval }) { return "exclamationmark.triangle" }
        if isAgentRunning { return "waveform" }
        switch lastKind {
        case .skipped: return "keyboard.badge.eye"
        case .approval: return "exclamationmark.triangle"
        case .failure: return "xmark.circle"
        case .success: return "checkmark.circle"
        case .ended: return "stop.circle"
        default: return "keyboard"
        }
    }

    var hookPath: String {
        Bundle.main.bundleURL
            .appendingPathComponent("Contents/MacOS/\(CodexNotifyHook.executableName)")
            .path
    }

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

    func isAgentEnabled(_ agent: WatchedAgent) -> Bool {
        enabledAgentIDs.contains(agent.rawValue)
    }

    func setAgent(_ agent: WatchedAgent, enabled: Bool) {
        if enabled {
            enabledAgentIDs.insert(agent.rawValue)
        } else {
            enabledAgentIDs.remove(agent.rawValue)
            tracker.disable(agent)
            feedback.remove(agent: agent)
        }
        UserDefaults.standard.set(Array(enabledAgentIDs), forKey: "enabledAgents")
        applyEnabledAgentsToWatcher()
        refreshCombinedActivity()
        if enabled, agent.usesLifecycleSignals, isWatching {
            notifyListener.restoreActiveEvents { [weak self] event in
                self?.handleNotify(event)
            }
        }
    }

    private func applyEnabledAgentsToWatcher() {
        watcher.updateEnabledAgents(Set(enabledAgentIDs.compactMap(WatchedAgent.init(rawValue:))))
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

    func installPiHook() {
        do {
            let changed = try PiLifecycleHook.install(hookPath: hookPath)
            piHookMessage = changed
                ? "Pi integration installed. Run /reload in open Pi sessions, or restart Pi."
                : "Pi integration is already installed."
            logger.log("Installed Pi lifecycle integration")
        } catch {
            piHookMessage = "Could not install the Pi integration: \(error.localizedDescription)"
            logger.error("Pi integration install failed: \(error.localizedDescription)")
        }
        refreshPiHookStatus()
    }

    func removePiHook() {
        do {
            let changed = try PiLifecycleHook.remove()
            piHookMessage = changed
                ? "Pi integration removed. Run /reload in open Pi sessions, or restart Pi."
                : "Pi integration was not installed."
            logger.log("Removed Pi lifecycle integration")
        } catch {
            piHookMessage = "Could not remove the Pi integration: \(error.localizedDescription)"
            logger.error("Pi integration removal failed: \(error.localizedDescription)")
        }
        refreshPiHookStatus()
    }

    func refreshPiHookStatus() {
        let url = PiLifecycleHook.defaultExtensionURL
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else {
            piHookStatus = .notInstalled
            return
        }
        do {
            let contents = try String(contentsOf: url, encoding: .utf8)
            piHookStatus = PiLifecycleHook.status(contents: contents, hookPath: hookPath)
        } catch {
            piHookStatus = .conflict
            piHookMessage = "Could not read the Pi integration: \(error.localizedDescription)"
        }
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
        guard isWatching, isAgentEnabled(event.agent) else {
            lastDeliveryNote = isWatching ? "Event ignored: this agent is disabled." : "Event ignored: monitoring is paused."
            return
        }
        tracker.receive(event)
    }

    private func refreshCombinedActivity() {
        activeAgentCounts = sessions.reduce(into: [:]) { $0[$1.agent, default: 0] += 1 }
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
               !sessions.contains(where: { $0.kind == .approval }) {
                animator.playLoopingWave(intensity: liveIntensity(silenced: isSilenced))
            }
        }
    }

    func playOutcome(kind: SignalKind, source: SignalSource, detail: String,
                     subject: String, requiredAgent: WatchedAgent? = nil,
                     ownerBundleID: String? = nil, record: Bool = true) {
        updateFeedbackSettings()
        let profile = resolvedProfile(agent: requiredAgent, kind: kind)
        feedback.submit(FeedbackRequest(kind: kind, source: source, subject: subject, detail: detail,
            agent: requiredAgent, ownerBundleID: ownerBundleID, profile: profile,
            record: record))
    }

    private func resumeRunningWaveIfNeeded() {
        guard isWatching, isAgentRunning, !feedback.isBusy, !sessions.contains(where: { $0.kind == .approval }) else { return }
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
        let waiting = sessions.filter { $0.kind == .approval }.count
        if waiting > 0 {
            statusMessage = waiting == 1 ? "1 job needs approval" : "\(waiting) jobs need approval"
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
        if let saved = UserDefaults.standard.array(forKey: "enabledAgents") as? [String] {
            enabledAgentIDs = Set(saved)
            if UserDefaults.standard.object(forKey: "commandAgentAdded") == nil {
                enabledAgentIDs.insert(WatchedAgent.command.rawValue)
                UserDefaults.standard.set(true, forKey: "commandAgentAdded")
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

    func resolvedProfile(agent: WatchedAgent?, kind: SignalKind) -> SignalProfile {
        if let agent, let profile = profiles[SignalProfile.key(agent: agent, kind: kind)] { return profile }
        return SignalProfile(pattern: AnimationPattern.forSignal(kind, user: selectedPattern), sound: soundEnabled,
            hapticDuration: hapticSeconds * kind.hapticDurationFactor, intensity: intensity)
    }

    func saveProfile(_ profile: SignalProfile?, agent: WatchedAgent, kind: SignalKind) {
        profiles[SignalProfile.key(agent: agent, kind: kind)] = profile
        if let data = try? JSONEncoder().encode(profiles) { UserDefaults.standard.set(data, forKey: "signalProfiles") }
    }

    func previewProfile(agent: WatchedAgent, kind: SignalKind) {
        playOutcome(kind: kind, source: .test, detail: "Profile preview",
                    subject: agent.displayName, requiredAgent: agent)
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
                        subject: session.title, requiredAgent: session.agent,
                        ownerBundleID: session.ownerBundleID, record: false)
                }
                self.lastReminders = self.lastReminders.filter { id, _ in self.sessions.contains { $0.id == id && $0.kind == .approval } }
            }
        }
        maintenanceTimer?.tolerance = 0.5
    }

    func acknowledgeApproval(_ id: String) { tracker.acknowledge(id) }

    func refreshClaudeStatus() {
        claudeInstalled = ClaudeLifecycleHook.isInstalled(try? Data(contentsOf: ClaudeLifecycleHook.settingsURL), hookPath: hookPath)
    }

    func setClaudeIntegration(installed: Bool) {
        do {
            try ClaudeLifecycleHook.update(hookPath: hookPath, install: installed)
            claudeMessage = installed ? "Installed. Restart existing Claude sessions to load the hooks." : "Removed. Other hooks were preserved."
        } catch { claudeMessage = "Could not change Claude integration: \(error.localizedDescription)" }
        refreshClaudeStatus()
    }

    var cliPath: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/codexwave").path
    }

    func installCommandHelper() {
        do {
            let url = URL(fileURLWithPath: cliPath)
            let fm = FileManager.default
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if (try? fm.destinationOfSymbolicLink(atPath: url.path)) == hookPath {
                cliMessage = "Command helper is installed at \(cliPath)."
                return
            }
            guard !fm.fileExists(atPath: url.path), (try? fm.attributesOfItem(atPath: url.path)) == nil else {
                cliMessage = "An unrelated file exists at \(cliPath). It was left unchanged."
                return
            }
            try fm.createSymbolicLink(atPath: url.path, withDestinationPath: hookPath)
            cliMessage = "Installed at \(cliPath). Use the full path if ~/.local/bin is not on PATH."
        } catch { cliMessage = "Could not install command helper: \(error.localizedDescription)" }
    }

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
