import Foundation
import AppKit
import IOKit
import CodexWaveBridge
import OSLog

enum BacklightBackend: String, CaseIterable, Sendable {
    case coreBrightness = "CoreBrightness"
    case ioKit = "IOKit"
    case simulation = "Preview only"
}

final class KeyboardBacklightController: ObservableObject, @unchecked Sendable {
    @Published var currentBrightness: Float = 0.5
    @Published var backend: BacklightBackend = .simulation
    @Published var isAvailable: Bool = false

    private let logger = Logger(subsystem: "com.codexwave.CodexWave", category: "Backlight")
    private let coreBrightness = CoreBrightnessBridge()
    private static let hardwareQueueKey = DispatchSpecificKey<Void>()
    private let hardwareQueue: DispatchQueue = {
        let queue = DispatchQueue(label: "CodexWave.Hardware", qos: .userInitiated)
        queue.setSpecific(key: KeyboardBacklightController.hardwareQueueKey, value: ())
        return queue
    }()
    private var ioKitService: io_object_t = 0
    private var hardwareBackend: BacklightBackend = .simulation
    private var simulatedBrightness: Float = 0.5
    /// Pending release of manual control (used by fadeUpStay to keep the light on).
    /// Only touched on hardwareQueue.
    private var releaseWorkItem: DispatchWorkItem?

    private func onHardwareQueue<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: Self.hardwareQueueKey) != nil {
            return work()
        }
        return hardwareQueue.sync(execute: work)
    }

    func initialize() {
        hardwareQueue.async { [weak self] in
            guard let self = self else { return }

            var resolved: BacklightBackend = .simulation
            if self.coreBrightness.open(), self.coreBrightness.usingKeyboardClient() {
                resolved = .coreBrightness
                self.logger.log("Initialized CoreBrightness backend (keyboardClient)")
            } else {
                #if arch(arm64)
                self.logger.log("KeyboardBrightnessClient unavailable on Apple Silicon; using preview only")
                #else
                if self.openIOKit() {
                    resolved = .ioKit
                    self.logger.log("Initialized IOKit backend")
                }
                #endif
            }

            if resolved == .simulation {
                self.logger.log("No writable keyboard backend – hardware stays untouched")
            }

            let finalBackend = resolved
            self.hardwareBackend = finalBackend
            let brightness = self.readBrightness(for: finalBackend)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.backend = finalBackend
                self.isAvailable = (finalBackend != .simulation)
                self.currentBrightness = brightness
            }
        }

        // Never leave the keyboard in manual-control mode if the app quits mid-animation.
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification,
                                               object: nil, queue: nil) { [weak self] _ in
            self?.endAnimation()
        }
    }

    private func readBrightness(for backend: BacklightBackend) -> Float {
        switch backend {
        case .coreBrightness:
            return coreBrightness.getBrightness()
        case .ioKit:
            return getIOKitBrightness()
        case .simulation:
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
            case .simulation:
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
            case .simulation:
                break
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.currentBrightness = clamped
        }
    }

    /// Takes manual control of the backlight (disables auto brightness, suspends idle dimming)
    /// so the system doesn't override or suppress the animation.
    func beginAnimation() {
        onHardwareQueue {
            self.releaseWorkItem?.cancel()
            self.releaseWorkItem = nil
            self.coreBrightness.beginManualControl()
            self.coreBrightness.unsuppressBacklight()
        }
    }

    /// Returns control to the system (restores auto brightness, idle dimming).
    /// Synchronous so it also completes reliably during app termination.
    func endAnimation() {
        onHardwareQueue {
            self.releaseWorkItem?.cancel()
            self.releaseWorkItem = nil
            self.coreBrightness.endManualControl()
        }
    }

    /// Keeps manual control for a while (e.g. so "Fade Up & Stay On" actually stays on),
    /// then returns control to the system automatically.
    func holdManualControl(for seconds: TimeInterval) {
        hardwareQueue.async { [weak self] in
            guard let self = self else { return }
            self.releaseWorkItem?.cancel()
            let item = DispatchWorkItem { [weak self] in
                self?.coreBrightness.endManualControl()
            }
            self.releaseWorkItem = item
            self.hardwareQueue.asyncAfter(deadline: .now() + seconds, execute: item)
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

    /// Reads the ambient light sensor directly from IORegistry ("als" service exposes
    /// a CurrentLux property). No subprocess, no private API, microsecond-cheap.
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
            self.releaseWorkItem?.cancel()
            self.releaseWorkItem = nil
            self.coreBrightness.endManualControl()
            self.coreBrightness.close()
        }
        if ioKitService != 0 {
            IOObjectRelease(ioKitService)
            ioKitService = 0
        }
    }

    // MARK: - IOKit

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
