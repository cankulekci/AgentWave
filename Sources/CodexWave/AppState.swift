import AppKit
import Foundation
import SwiftUI
import Combine
import OSLog
import CodexWaveCore

@MainActor
final class AppState: ObservableObject {
    @Published var selectedPattern: AnimationPattern = .breathing
    @Published var isWatching = true
    @Published var isCodexRunning = false
    @Published var lastCompletion: Date? = nil
    @Published var statusMessage: String = "Watching for agents..."
    @Published var lastRunSkipped: Bool = false
    @Published var lastKind: SignalKind? = nil
    @Published var ambientLightEnabled: Bool = false
    @Published var ambientLightThreshold: Float = 800.0
    @Published var currentLux: Float = -1.0
    @Published var hapticEnabled: Bool = true
    @Published var hapticDuration: Double = 3.0
    @Published var intensity: Float = IntensitySetting.default
    @Published var soundEnabled: Bool = false
    @Published var respectFocus: Bool = false
    @Published var runningGlowEnabled: Bool = false
    @Published var muteUntil: Date? = nil
    @Published var elapsedText: String = ""
    @Published var recent: [CompletionRecord] = []
    @Published var hookStatus: HookInstallStatus = .notInstalled
    @Published var hookMessage: String = ""
    @Published var hookCanRestorePrevious: Bool = false
    @Published var enabledAgentIDs: Set<String> = Set(WatchedAgent.defaultEnabled.map(\.rawValue))
    @Published var activeAgentCounts: [WatchedAgent: Int] = [:]

    let watcher = CodexProcessWatcher()
    let backlight = KeyboardBacklightController()
    let animator = AnimationEngine()

    private let logger = Logger(subsystem: "com.codexwave.CodexWave", category: "AppState")
    private let focus = FocusMonitor()
    private let notifyListener = NotifyListener()
    private var cancellables = Set<AnyCancellable>()
    private var runStartedAt: Date?
    private var lastCodexNotify: (date: Date, kind: SignalKind, subject: String)?
    private var signalGeneration: UInt64 = 0
    private var ambientTimer: Timer?
    private var elapsedTimer: Timer?
    private var muteTimer: Timer?
    private var iconResetTimer: Timer?

    init() {
        animator.controller = backlight
        animator.onPlayFinished = { [weak self] in
            self?.resumeRunningBreathIfNeeded()
        }

        watcher.onActivityChanged = { [weak self] counts in
            guard let self else { return }
            self.activeAgentCounts = counts
            self.isCodexRunning = !counts.isEmpty

            if counts.isEmpty {
                self.runStartedAt = nil
                self.stopElapsedTimer()
                self.elapsedText = ""
                if self.animator.isLooping {
                    self.animator.cancel()
                }
                if self.isWatching, self.lastKind == .running {
                    self.lastKind = nil
                    self.statusMessage = "Watching for agents..."
                }
            } else {
                if self.runStartedAt == nil {
                    self.runStartedAt = Date()
                    self.startElapsedTimer()
                }
                self.updateRunningStatus()
            }
        }

        watcher.onStarted = { [weak self] _ in
            guard let self else { return }
            self.lastRunSkipped = false
            self.lastKind = .running
            if self.runningGlowEnabled, !self.animator.isAnimating {
                self.animator.playLoopingBreath(intensity: self.liveIntensity(silenced: self.isSilenced))
            }
        }

        watcher.onFinished = { [weak self] agent in
            guard let self else { return }
            if agent == .codex {
                if let notify = self.lastCodexNotify,
                   CompletionDebounce.shouldIgnoreProcessExit(lastNotify: notify.date) {
                    self.statusMessage = self.statusMessage(
                        for: notify.kind,
                        source: .notify,
                        subject: notify.subject
                    )
                    self.lastKind = notify.kind
                    self.lastCodexNotify = nil
                    self.logger.log("process exit ignored after matching recent notify outcome")
                    // Notify already played the cue; don't leave idle breath looping.
                    if self.animator.isLooping {
                        self.animator.cancel()
                    }
                    return
                }
                self.lastCodexNotify = nil
            }

            self.playOutcome(
                kind: .ended,
                source: .process,
                detail: "\(agent.displayName) ended",
                respectSmartLight: true,
                subject: agent.displayName,
                requiredAgent: agent
            )
        }

        loadSettings()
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
                    self.resumeRunningBreathIfNeeded()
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
        notifyListener.start { [weak self] event in
            self?.handleNotify(event)
        }

        if respectFocus {
            focus.requestAuthorizationIfNeeded()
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
        QuietPolicy.silenceHapticsAndSound(
            muteUntil: muteUntil,
            respectFocus: respectFocus,
            focusActive: focus.isFocused
        )
    }

    var isMutedNow: Bool {
        QuietPolicy.isMuted(muteUntil: muteUntil)
    }

    var activeAgentSummary: String {
        let active = WatchedAgent.allCases.filter { activeAgentCounts[$0, default: 0] > 0 }
        guard !active.isEmpty else { return "No active agents" }
        if active.count == 1, let agent = active.first {
            let count = activeAgentCounts[agent, default: 0]
            return count > 1 ? "\(agent.displayName) · \(count) processes" : agent.displayName
        }
        return "\(active.count) agents active"
    }

    var hasAmbientReading: Bool {
        currentLux.isFinite && currentLux >= 0
    }

    var menuIcon: String {
        if !isWatching { return "pause.circle" }
        if isMutedNow { return "speaker.slash" }
        if isCodexRunning { return "waveform" }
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
            threshold: ambientLightThreshold
        )
    }

    func updateAmbientLightReading() async {
        let reading = await backlight.getAmbientLightLux()
        currentLux = reading.isFinite ? reading : -1
    }

    func startAmbientLightTimer(interval: TimeInterval = 10.0) {
        ambientTimer?.invalidate()
        ambientTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.updateAmbientLightReading()
            }
        }
        ambientTimer?.tolerance = interval / 5
    }

    func toggleWatching() {
        isWatching.toggle()
        if isWatching {
            watcher.start()
            statusMessage = "Watching for agents..."
        } else {
            signalGeneration &+= 1
            lastCodexNotify = nil
            watcher.stop()
            animator.cancel()
            isCodexRunning = false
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
            respectSmartLight: false,
            subject: "Preview"
        )
    }

    func muteForFifteenMinutes() {
        muteUntil = Date().addingTimeInterval(15 * 60)
        statusMessage = "Quiet for 15 min"
        scheduleMuteClear()
    }

    func clearMute() {
        muteUntil = nil
        muteTimer?.invalidate()
        muteTimer = nil
        if isWatching && !isCodexRunning {
            statusMessage = "Watching for agents..."
        }
    }

    func isAgentEnabled(_ agent: WatchedAgent) -> Bool {
        enabledAgentIDs.contains(agent.rawValue)
    }

    func setAgent(_ agent: WatchedAgent, enabled: Bool) {
        if enabled {
            enabledAgentIDs.insert(agent.rawValue)
        } else {
            enabledAgentIDs.remove(agent.rawValue)
        }
        UserDefaults.standard.set(Array(enabledAgentIDs), forKey: "enabledAgents")
        applyEnabledAgentsToWatcher()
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
            let liveStatus = CodexNotifyHook.status(configText: existing)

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
                let previous = try String(contentsOf: backup, encoding: .utf8)
                let next = CodexNotifyHook.restoringInstall(in: current, from: previous)
                try writePrivate(next, to: url)
                try fileManager.removeItem(at: backup)
                hookMessage = "Previous notify configuration restored."
            } else if fileManager.fileExists(atPath: url.path) {
                let current = try String(contentsOf: url, encoding: .utf8)
                let next = CodexNotifyHook.removingInstall(from: current)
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
                hookStatus = CodexNotifyHook.status(configText: text)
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
        guard isWatching, isAgentEnabled(.codex) else {
            logger.log("notify ignored while paused or Codex disabled")
            return
        }
        let subject = event.project.map { "Codex · \($0)" } ?? "Codex"
        lastCodexNotify = (Date(), event.kind, subject)
        logger.log("notify \(event.type) kind=\(event.kind.rawValue)")
        playOutcome(
            kind: event.kind,
            source: .notify,
            detail: event.summary,
            respectSmartLight: true,
            subject: subject,
            requiredAgent: .codex
        )
    }

    private func playOutcome(
        kind: SignalKind,
        source: SignalSource,
        detail: String,
        respectSmartLight: Bool,
        subject: String,
        requiredAgent: WatchedAgent? = nil
    ) {
        signalGeneration &+= 1
        let requestedGeneration = signalGeneration
        Task { [weak self] in
            guard let self else { return }
            let rawReading = await self.backlight.getAmbientLightLux()
            guard requestedGeneration == self.signalGeneration else { return }
            guard source == .test || self.isWatching else { return }
            if let requiredAgent, !self.isAgentEnabled(requiredAgent) { return }
            let reading = rawReading.isFinite ? rawReading : -1
            self.currentLux = reading

            if respectSmartLight, kind != .approval, !self.shouldPlayAnimation(lux: reading) {
                self.statusMessage = "Skipped: ambient reading exceeded the threshold."
                self.lastRunSkipped = true
                self.lastKind = .skipped
                self.lastCompletion = Date()
                self.record(CompletionRecord(kind: .skipped, source: source, detail: detail))
                return
            }

            self.lastRunSkipped = false
            self.lastKind = kind
            if source != .test {
                self.lastCompletion = Date()
            }
            self.statusMessage = self.statusMessage(for: kind, source: source, subject: subject)

            let silenced = self.isSilenced
            let intensity = QuietPolicy.effectiveIntensity(base: self.intensity, silenced: silenced)
            let pattern = AnimationPattern.forSignal(kind, user: self.selectedPattern)
            let haptic = silenced ? 0 : self.hapticSeconds * kind.hapticDurationFactor

            self.animator.play(
                pattern,
                hapticDuration: haptic,
                hapticInterval: kind.hapticInterval,
                intensity: intensity
            )

            if self.soundEnabled, !silenced, kind != .skipped {
                CompletionSound.play()
            }

            if source != .test {
                self.record(CompletionRecord(kind: kind, source: source, detail: detail))
            }
            if kind == .success || kind == .ended {
                self.scheduleIconReset(for: kind)
            }
        }
    }

    private func resumeRunningBreathIfNeeded() {
        guard isWatching, isCodexRunning else { return }
        lastKind = .running
        updateRunningStatus()
        guard runningGlowEnabled else { return }
        animator.playLoopingBreath(intensity: liveIntensity(silenced: isSilenced))
    }

    private func liveIntensity(silenced: Bool) -> Float {
        QuietPolicy.effectiveIntensity(base: intensity, silenced: silenced)
    }

    private func record(_ item: CompletionRecord) {
        recent = CompletionHistory.appending(item, to: recent)
        if let data = try? JSONEncoder().encode(recent) {
            UserDefaults.standard.set(data, forKey: "recentCompletions")
        }
    }

    func clearHistory() {
        recent = []
        UserDefaults.standard.removeObject(forKey: "recentCompletions")
    }

    func copyDiagnostics() {
        let agents = WatchedAgent.allCases
            .filter { activeAgentCounts[$0, default: 0] > 0 }
            .map { "\($0.displayName):\(activeAgentCounts[$0, default: 0])" }
            .joined(separator: ", ")
        let enabled = WatchedAgent.allCases
            .filter { isAgentEnabled($0) }
            .map(\.displayName)
            .joined(separator: ", ")

        let text = """
        CodexWave \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"))
        Monitor: \(isWatching ? "watching" : "paused")
        Keyboard backend: \(backlight.backend.rawValue)
        Hardware available: \(backlight.isAvailable)
        Active agents: \(agents.isEmpty ? "none" : agents)
        Enabled agents: \(enabled)
        Codex hook: \(hookStatusText)
        Run glow: \(runningGlowEnabled)
        Smart Light: \(ambientLightEnabled)
        Ambient reading: \(hasAmbientReading ? String(Int(currentLux.rounded())) : "unavailable")
        Quiet: \(isMutedNow)
        Focus respect: \(respectFocus)
        """

        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        statusMessage = "Diagnostics copied"
    }

    private var hookStatusText: String {
        switch hookStatus {
        case .installed: return "installed"
        case .otherNotify: return "another notify command"
        case .missingConfig: return "no Codex config"
        case .notInstalled: return "not installed"
        }
    }

    private func startElapsedTimer() {
        stopElapsedTimer()
        updateElapsed()
        elapsedTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateElapsed()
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
        if isCodexRunning {
            updateRunningStatus()
        }
    }

    private func updateRunningStatus() {
        let suffix = elapsedText.isEmpty ? "" : " · \(elapsedText)"
        statusMessage = "\(activeAgentSummary) running\(suffix)"
    }

    private func statusMessage(for kind: SignalKind, source: SignalSource, subject: String) -> String {
        if source == .test {
            return "Previewing \(selectedPattern.displayName)"
        }
        switch kind {
        case .success: return "\(subject) completed"
        case .ended: return "\(subject) ended"
        case .failure: return "\(subject) reported a failure"
        case .approval: return "\(subject) needs approval"
        case .skipped: return "Signal skipped"
        case .running: return "\(subject) running"
        }
    }

    private func scheduleMuteClear() {
        muteTimer?.invalidate()
        guard let muteUntil else { return }
        let delay = muteUntil.timeIntervalSinceNow
        guard delay > 0 else {
            clearMute()
            return
        }
        muteTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.clearMute()
            }
        }
    }

    private func scheduleIconReset(for kind: SignalKind) {
        iconResetTimer?.invalidate()
        iconResetTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.lastKind == kind, !self.isCodexRunning else { return }
                self.lastKind = nil
                if self.isWatching {
                    self.statusMessage = "Watching for agents..."
                }
            }
        }
    }

    private func loadSettings() {
        if let saved = UserDefaults.standard.string(forKey: "selectedPattern"),
           let pattern = AnimationPattern(rawValue: saved) {
            selectedPattern = pattern
        }

        if UserDefaults.standard.object(forKey: "ambientLightEnabled") != nil {
            ambientLightEnabled = UserDefaults.standard.bool(forKey: "ambientLightEnabled")
        }
        if UserDefaults.standard.object(forKey: "ambientLightThreshold") != nil {
            let stored = UserDefaults.standard.float(forKey: "ambientLightThreshold")
            ambientLightThreshold = stored.isFinite ? min(2000, max(50, stored)) : 800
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
            recent = decoded.prefix(CompletionHistory.limit).map { record in
                guard record.source == .notify,
                      !record.detail.hasPrefix("Codex ·"),
                      record.detail != "Codex notification" else { return record }
                var sanitized = record
                sanitized.detail = "Codex notification"
                return sanitized
            }
            if let encoded = try? JSONEncoder().encode(recent) {
                UserDefaults.standard.set(encoded, forKey: "recentCompletions")
            }
        }
        if let saved = UserDefaults.standard.array(forKey: "enabledAgents") as? [String] {
            enabledAgentIDs = Set(saved)
        }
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
