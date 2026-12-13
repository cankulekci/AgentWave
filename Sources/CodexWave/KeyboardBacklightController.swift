import Foundation
import AppKit
import IOKit
import CodexWaveBridge
import OSLog

enum BacklightBackend: String, CaseIterable, Sendable {
    case coreBrightness = "CoreBrightness"
    case ioKit = "IOKit"
    case unavailable = "Unavailable"
}

final class KeyboardBacklightController: ObservableObject, @unchecked Sendable {
    @Published var currentBrightness: Float = 0.5
    @Published var backend: BacklightBackend = .unavailable
    @Published var isAvailable: Bool = false
    /// An earlier CodexWave version left the keyboard's inactivity timeout at one
    /// hour and its original value is unknown. The user must choose it again.
    @Published var idleTimeoutNeedsRepair = false

    private let logger = Logger(subsystem: "com.codexwave.CodexWave", category: "Backlight")
    private let coreBrightness = CoreBrightnessBridge()
    private static let hardwareQueueKey = DispatchSpecificKey<Void>()
    private let hardwareQueue: DispatchQueue = {
        let queue = DispatchQueue(label: "CodexWave.Hardware", qos: .userInitiated)
        queue.setSpecific(key: KeyboardBacklightController.hardwareQueueKey, value: ())
        return queue
    }()
    private var ioKitService: io_object_t = 0
    private var hardwareBackend: BacklightBackend = .unavailable
    private var simulatedBrightness: Float = 0.5
    private var animationStartingBrightness: Float?
    private let journal: BacklightRecoveryJournal

    init(recoveryDirectory: URL? = nil) {
        journal = BacklightRecoveryJournal(directory: recoveryDirectory ?? Self.defaultRecoveryDirectory)
    }

    static var defaultRecoveryDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("CodexWave", isDirectory: true)
    }

    private func onHardwareQueue<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: Self.hardwareQueueKey) != nil {
            return work()
        }
        return hardwareQueue.sync(execute: work)
    }

    func initialize() {
        hardwareQueue.async { [weak self] in
            guard let self = self else { return }

            var resolved: BacklightBackend = .unavailable
            if self.coreBrightness.open(), self.coreBrightness.usingKeyboardClient() {
                resolved = .coreBrightness
                self.logger.log("Initialized CoreBrightness backend (keyboardClient)")
            } else {
                #if arch(arm64)
                self.logger.log("KeyboardBrightnessClient unavailable on Apple Silicon")
                #else
                if self.openIOKit() {
                    resolved = .ioKit
                    self.logger.log("Initialized IOKit backend")
                }
                #endif
            }

            if resolved == .unavailable {
                self.logger.log("No writable keyboard backend – hardware stays untouched")
            }

            let finalBackend = resolved
            self.hardwareBackend = finalBackend
            let needsRepair = finalBackend == .coreBrightness ? self.recoverFromInterruptedEffect() : false
            let brightness = self.readBrightness(for: finalBackend)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.backend = finalBackend
                self.isAvailable = (finalBackend != .unavailable)
                self.currentBrightness = brightness
                self.idleTimeoutNeedsRepair = needsRepair
            }
        }

        // Never leave the keyboard in manual-control mode if the app quits mid-animation.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: nil) { [weak self] _ in
            self?.endAnimation()
        }
        installTerminationSignalHandlers()
    }

    /// Restores settings saved before an effect that never finished (crash,
    /// `kill`, power loss). Returns true when the inactivity timeout is still at
    /// an earlier version's override and no record says what it was.
    private func recoverFromInterruptedEffect() -> Bool {
        if let record = journal.read() {
            coreBrightness.restoreAutoBrightness(record.autoBrightness, idleDimTime: record.idleDimTime,
                                                 brightness: record.brightness)
            journal.clear()
            logger.log("Restored keyboard backlight settings left by an interrupted effect")
            return false
        }
        return coreBrightness.idleDimTime() == BacklightRecoveryJournal.legacyOverrideIdleDimTime
    }

    /// Called when the Signals pane appears: the user may have chosen a timeout in System Settings.
    func refreshIdleTimeoutRepair() {
        hardwareQueue.async { [weak self] in
            guard let self, self.hardwareBackend == .coreBrightness, self.animationStartingBrightness == nil else { return }
            let needsRepair = self.journal.read() == nil
                && self.coreBrightness.idleDimTime() == BacklightRecoveryJournal.legacyOverrideIdleDimTime
            DispatchQueue.main.async { self.idleTimeoutNeedsRepair = needsRepair }
        }
    }

    /// `pkill` and logout send SIGTERM, which skips `willTerminate`. Hand the
    /// light back before exiting so the keyboard never stays under manual control.
    private var signalSources: [DispatchSourceSignal] = []
    private func installTerminationSignalHandlers() {
        guard signalSources.isEmpty else { return }
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                self?.endAnimation()
                exit(0)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    private func readBrightness(for backend: BacklightBackend) -> Float {
        switch backend {
        case .coreBrightness:
            return coreBrightness.getBrightness()
        case .ioKit:
            return getIOKitBrightness()
        case .unavailable:
            return simulatedBrightness
        }
    }

    func getBrightness() -> Float {
        onHardwareQueue {
            switch self.hardwareBackend {
            case .coreBrightness:
                return self.coreBrightness.getBrightness()
            case .ioKit:
                return self.getIOKitBrightness()
            case .unavailable:
                return self.simulatedBrightness
            }
        }
    }

    func setBrightness(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        onHardwareQueue {
            self.simulatedBrightness = clamped
            switch self.hardwareBackend {
            case .coreBrightness:
                if !self.coreBrightness.setBrightness(clamped) {
                    self.logger.error("KeyboardBrightnessClient setBrightness returned NO")
                }
            case .ioKit:
                self.setIOKitBrightness(clamped)
            case .unavailable:
                break
            }
        }
        // Frames arrive at 60 Hz from a background task; publishing each one
        // would only churn the main thread. Restores still publish below.
    }

    /// Takes manual control of the backlight and returns the brightness from
    /// before the first animation in a chain. Preempting signals reuse that
    /// value instead of treating an in-flight dark frame as the new baseline.
    @discardableResult
    func beginAnimation() -> Float {
        onHardwareQueue {
            if animationStartingBrightness == nil {
                animationStartingBrightness = readBrightness(for: hardwareBackend)
            }
            if hardwareBackend == .coreBrightness {
                // Saved before any change, so a kill mid-effect can be undone on next launch.
                journal.recordIfAbsent(BacklightRecoveryRecord(
                    autoBrightness: coreBrightness.autoBrightnessEnabled(), idleDimTime: coreBrightness.idleDimTime(),
                    brightness: animationStartingBrightness ?? 0, savedAt: Date()))
            }
            self.coreBrightness.beginManualControl()
            self.coreBrightness.unsuppressBacklight()
            return animationStartingBrightness ?? simulatedBrightness
        }
    }

    /// Restores the pre-animation brightness before returning control to the
    /// system. Synchronous so termination cannot strand a partial frame.
    func endAnimation(turnOff: Bool = false) {
        let restoredBrightness = onHardwareQueue { () -> Float? in
            let original = animationStartingBrightness.map { turnOff ? 0 : $0 }
            if let original {
                simulatedBrightness = original
                switch hardwareBackend {
                case .coreBrightness:
                    if !coreBrightness.setBrightness(original) {
                        logger.error("KeyboardBrightnessClient restore returned NO")
                    }
                case .ioKit:
                    setIOKitBrightness(original)
                case .unavailable:
                    break
                }
            }
            animationStartingBrightness = nil
            self.coreBrightness.endManualControl()
            journal.clear()
            return original
        }
        if let restoredBrightness {
            DispatchQueue.main.async { [weak self] in
                self?.currentBrightness = restoredBrightness
            }
        }
    }

    func restoreSystemControl() {
        endAnimation()
    }

    func isBacklightSuppressed() -> Bool {
        onHardwareQueue {
            self.coreBrightness.isBacklightSuppressed()
        }
    }

    func getAmbientLightLux() async -> Float {
        await withCheckedContinuation { continuation in
            hardwareQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: -1)
                    return
                }

                if self.coreBrightness.isOpen() {
                    let reading = self.coreBrightness.getAmbientLightLux()
                    if reading >= 0 {
                        continuation.resume(returning: reading)
                        return
                    }
                }

                continuation.resume(returning: self.readLuxFromIOKit() ?? -1)
            }
        }
    }

    /// The ambient sensor exposes CurrentLux under the IORegistry als service.
    private func readLuxFromIOKit() -> Float? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("als"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        return Self.findLux(in: service, depth: 0)
    }

    private static func findLux(in entry: io_registry_entry_t, depth: Int) -> Float? {
        if let prop = IORegistryEntryCreateCFProperty(entry, "CurrentLux" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
           CFGetTypeID(prop) == CFNumberGetTypeID() {
            var value: Float = 0
            if CFNumberGetValue(unsafeBitCast(prop, to: CFNumber.self), .floatType, &value) {
                return value
            }
        }
        guard depth < 6 else { return nil }

        var iterator = io_iterator_t()
        guard IORegistryEntryGetChildIterator(entry, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }

        while case let child = IOIteratorNext(iterator), child != 0 {
            defer { IOObjectRelease(child) }
            if let lux = findLux(in: child, depth: depth + 1) {
                return lux
            }
        }
        return nil
    }

    deinit {
        onHardwareQueue {
            self.coreBrightness.endManualControl()
            self.coreBrightness.close()
        }
        if ioKitService != 0 {
            IOObjectRelease(ioKitService)
            ioKitService = 0
        }
    }



    private func openIOKit() -> Bool {
        let matching = IOServiceMatching("AppleHIDKeyboardBacklight")
        if matching == nil {
            return false
        }

        var service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        if service == 0 {
            service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleBacklight"))
        }
        if service == 0 {
            return false
        }

        ioKitService = service
        return true
    }

    private func getIOKitBrightness() -> Float {
        guard ioKitService != 0 else { return simulatedBrightness }

        var value: Float = 0
        let key = "Brightness" as CFString
        if let prop = IORegistryEntryCreateCFProperty(ioKitService, key, kCFAllocatorDefault, 0)?.takeRetainedValue() {
            if CFGetTypeID(prop) == CFNumberGetTypeID() {
                let number = unsafeBitCast(prop, to: CFNumber.self)
                CFNumberGetValue(number, .floatType, &value)
            }
        }

        return value
    }

    private func setIOKitBrightness(_ value: Float) {
        guard ioKitService != 0 else { return }

        var value = value
        if let number = CFNumberCreate(kCFAllocatorDefault, .floatType, &value) {
            IORegistryEntrySetCFProperty(ioKitService, "Brightness" as CFString, number)
        }
    }
}
