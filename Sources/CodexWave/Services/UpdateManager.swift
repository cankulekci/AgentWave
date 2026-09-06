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
    @Published var credentialSource: UpdateCredentialSource {
        didSet { UserDefaults.standard.set(credentialSource.rawValue, forKey: "updates.credentialSource") }
    }
    @Published private(set) var status = "Ready to check for updates." {
        didSet {
            UserDefaults.standard.set(status, forKey: "updates.status")
            logger.info("\(self.status, privacy: .public)")
        }
    }
    @Published private(set) var lastChecked: Date?
    @Published private(set) var isConnecting = false
    @Published private(set) var canCheck = false
    private let logger = Logger(subsystem: "com.codexwave.CodexWave", category: "Updates")
    private var timer: Timer?
    private var started = false
    private var observation: AnyCancellable?
    private var requestTask: Task<Void, Never>?
    private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)

    var version: String {
        let info = Bundle.main.infoDictionary ?? [:]
        return "\(info["CFBundleShortVersionString"] as? String ?? "Unknown") (\(info["CFBundleVersion"] as? String ?? "?"))"
    }

    private override init() {
        let defaults = UserDefaults.standard
        automaticallyChecks = defaults.object(forKey: "updates.automaticChecks") as? Bool ?? true
        credentialSource = UpdateCredentialSource(rawValue: defaults.string(forKey: "updates.credentialSource") ?? "") ?? .githubCLI
        lastChecked = defaults.object(forKey: "updates.lastChecked") as? Date
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true
        do {
            // Authentication is refreshed before every check. Our daily timer owns scheduling.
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
        guard !isConnecting, canCheck else { return }
        if controller.updater.sessionInProgress {
            if userInitiated { controller.checkForUpdates(nil) }
            return
        }
        isConnecting = true
        status = "Connecting to GitHub…"
        UserDefaults.standard.set(Date(), forKey: "updates.lastAttempt")
        let source = credentialSource
        requestTask = Task { [weak self] in
            guard let self else { return }
            do {
                let token = try await Task.detached(priority: .utility) { try UpdateCredentials.load(source: source) }.value
                try await self.validateAccess(token: token)
                self.controller.updater.httpHeaders = try GitHubUpdateChannel.headers(for: GitHubUpdateChannel.feedURL, token: token)
                self.status = "Checking for updates…"
                self.isConnecting = false
                if userInitiated { self.controller.checkForUpdates(nil) }
                else { self.controller.updater.checkForUpdatesInBackground() }
            } catch {
                self.isConnecting = false
                self.status = (error as? GitHubUpdateError)?.localizedDescription ?? GitHubUpdateError.network.localizedDescription
            }
        }
    }

    func saveToken(_ token: String) {
        guard !isConnecting, !controller.updater.sessionInProgress else { return }
        isConnecting = true
        status = "Checking repository access…"
        requestTask = Task { [weak self] in
            guard let self else { return }
            defer { self.isConnecting = false }
            do {
                try await self.validateAccess(token: token)
                try await Task.detached(priority: .utility) { try UpdateCredentials.save(token) }.value
                self.credentialSource = .keychain
                self.status = "Token saved in Keychain. Ready to check for updates."
            } catch {
                self.status = (error as? GitHubUpdateError)?.localizedDescription ?? GitHubUpdateError.network.localizedDescription
            }
        }
    }

    func removeToken() {
        do {
            try UpdateCredentials.remove()
            credentialSource = .githubCLI
            status = "Saved token removed. GitHub CLI sign-in will be used."
        } catch { status = GitHubUpdateError.keychain.localizedDescription }
    }

    private func validateAccess(token: String) async throws {
        var request = URLRequest(url: GitHubUpdateChannel.repositoryURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.allHTTPHeaderFields = try GitHubUpdateChannel.headers(for: request.url!, token: token)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (_, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw GitHubUpdateError.network }
        try GitHubUpdateChannel.validateResponse(statusCode: response.statusCode)
    }

    func feedURLString(for updater: SPUUpdater) -> String? { GitHubUpdateChannel.feedURL.absoluteString }

    func updater(_ updater: SPUUpdater, willDownloadUpdate item: SUAppcastItem, with request: NSMutableURLRequest) {
        // Feed and archive endpoints require different GitHub media types.
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        guard let url = request.url, GitHubUpdateChannel.acceptsCredential(for: url) else {
            request.setValue(nil, forHTTPHeaderField: "Authorization")
            return
        }
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        markChecked()
        status = "CodexWave \(item.displayVersionString) is available."
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        markChecked()
        status = "CodexWave is up to date."
    }

    func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        controller.updater.httpHeaders = nil
        if let error = error as NSError?, error.code != SUError.noUpdateError.rawValue {
            status = "Could not finish the update. Check your GitHub access and connection, then try again."
        }
    }

    private func markChecked() {
        lastChecked = Date()
        UserDefaults.standard.set(lastChecked, forKey: "updates.lastChecked")
    }
}
