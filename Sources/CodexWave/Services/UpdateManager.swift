import AppKit
import Combine
import CodexWaveCore
import OSLog
import Sparkle

@MainActor
final class UpdateManager: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = UpdateManager()
    @Published var automaticallyChecks: Bool {
        didSet {
            UserDefaults.standard.set(automaticallyChecks, forKey: "updates.automaticChecks")
            if automaticallyChecks && started { checkIfDue() }
        }
    }
    @Published private(set) var status = "Ready to check for updates." {
        didSet {
            UserDefaults.standard.set(status, forKey: "updates.status")
            logger.info("\(self.status, privacy: .public)")
        }
    }
    @Published private(set) var lastChecked: Date?
    @Published private(set) var isChecking = false
    @Published private(set) var canCheck = false
    private let logger = Logger(subsystem: "com.codexwave.CodexWave", category: "Updates")
    private var timer: Timer?
    private var started = false
    private var observation: AnyCancellable?
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "Unknown") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }

    private override init() {
        let defaults = UserDefaults.standard
        automaticallyChecks = defaults.object(forKey: "updates.automaticChecks") as? Bool ?? true
        LegacyUpdateSettings.removeAuthentication()
        lastChecked = defaults.object(forKey: "updates.lastChecked") as? Date
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true
        do {
            // Keep the daily schedule in one place; Sparkle handles each update session.
            controller.updater.automaticallyChecksForUpdates = false
            controller.updater.sendsSystemProfile = false
            controller.updater.userAgentString = "CodexWave-Updater"
            try controller.updater.start()
            observation = controller.updater.publisher(for: \.canCheckForUpdates)
                .sink { [weak self] value in self?.canCheck = value }
            timer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.checkIfDue() }
            }
            timer?.tolerance = 60
            checkIfDue()
        } catch {
            status = "The updater could not start. Reinstall CodexWave from a current build."
        }
    }

    func checkIfDue() {
        guard automaticallyChecks else { return }
        let lastAttempt = UserDefaults.standard.object(forKey: "updates.lastAttempt") as? Date
        if GitHubUpdateChannel.checkIsDue(now: Date(), lastAttempt: lastAttempt) { check(userInitiated: false) }
    }

    func check(userInitiated: Bool = true) {
        guard canCheck else { return }
        if controller.updater.sessionInProgress {
            if userInitiated { controller.checkForUpdates(nil) }
            return
        }
        isChecking = true
        status = "Checking for updates…"
        UserDefaults.standard.set(Date(), forKey: "updates.lastAttempt")
        if userInitiated { controller.checkForUpdates(nil) }
        else { controller.updater.checkForUpdatesInBackground() }
    }

    func feedURLString(for updater: SPUUpdater) -> String? { GitHubUpdateChannel.feedURL.absoluteString }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        markChecked()
        status = "CodexWave \(item.displayVersionString) is available."
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        markChecked()
        status = "CodexWave is up to date."
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        isChecking = false
        if let error = error as NSError?, error.code != SUError.noUpdateError.rawValue {
            status = "Updates are unavailable right now. Please try again later."
        }
    }

    private func markChecked() {
        lastChecked = Date()
        UserDefaults.standard.set(lastChecked, forKey: "updates.lastChecked")
    }
}
