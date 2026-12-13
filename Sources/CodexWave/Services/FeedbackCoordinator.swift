import AppKit
import Foundation
import CodexWaveCore

struct FeedbackRequest {
    var kind: SignalKind
    var source: SignalSource
    var subject: String
    var detail: String
    var integration: IntegrationID?
    var ownerBundleID: String?
    var profile: SignalProfile
    var record = true

    fileprivate var canGroupWithCompletions: Bool {
        source != .test && (kind == .success || kind == .ended)
    }
}

@MainActor
final class FeedbackCoordinator {
    var animator: AnimationEngine!
    var backlight: KeyboardBacklightController!
    lazy var notifications = DesktopNotifications()
    var groupCompletions = true
    var silenceForegroundSound = false
    var notificationsEnabled = false
    var ambientEnabled = true
    var ambientThreshold: Float = SmartLightPolicy.defaultThreshold
    var isFocused: () -> Bool = { false }
    var isIntegrationEnabled: (IntegrationID) -> Bool = { _ in true }
    var onRecord: ((CompletionRecord) -> Void)?
    var onStatus: ((SignalKind, String, String, Float) -> Void)?
    var onIdle: (() -> Void)?
    static let maximumPending = 64
    private(set) var pending: [FeedbackRequest] = []
    private(set) var droppedSignals = 0
    private var task: Task<Void, Never>?
    private var groupingDelay: Task<Void, Never>?

    var isBusy: Bool { task != nil }

    func submit(_ request: FeedbackRequest) {
        if pending.count >= Self.maximumPending {
            droppedSignals += 1
            if let index = pending.firstIndex(where: { !$0.kind.isAttention }) {
                pending.remove(at: index)
            } else if request.kind.isAttention {
                pending.removeLast()
            } else { return }
        }
        if request.kind.isAttention {
            pending.insert(request, at: 0)
            groupingDelay?.cancel()
            // Keep the light where it is; the attention signal continues from this level.
            animator.interrupt()
        } else { pending.append(request) }
        guard task == nil else { return }
        task = Task { [weak self] in await self?.drain() }
    }

    func clear() {
        task?.cancel()
        task = nil
        groupingDelay?.cancel()
        groupingDelay = nil
        pending = []
        droppedSignals = 0
        animator.cancel()
        TrackpadHaptics.shared.stop()
    }

    func remove(integration: IntegrationID) {
        pending.removeAll { $0.integration == integration }
    }

    private func drain() async {
        if groupCompletions, pending.first?.canGroupWithCompletions == true, !Task.isCancelled {
            // An urgent request wakes the drain without waiting for the grouping window.
            let delay = Task { _ = try? await Task.sleep(for: .milliseconds(650)) }
            groupingDelay = delay
            await delay.value
            guard !Task.isCancelled else { return }
            groupingDelay = nil
        }
        while !pending.isEmpty, !Task.isCancelled {
            let first = pending.removeFirst()
            var batch = [first]
            if groupCompletions, first.canGroupWithCompletions {
                while let next = pending.first, next.canGroupWithCompletions,
                      next.profile == first.profile, next.ownerBundleID == first.ownerBundleID {
                    batch.append(pending.removeFirst())
                }
            }
            await deliver(batch)
            if Task.isCancelled { return }
            while animator.isAnimating && !animator.isLooping && !Task.isCancelled,
                  first.kind.isAttention || pending.first?.kind.isAttention != true {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            // An urgent request can arrive while a delivery awaits the sensor or notifications.
            if !Task.isCancelled, !first.kind.isAttention, animator.isAnimating, pending.first?.kind.isAttention == true {
                animator.interrupt()
            }
        }
        guard !Task.isCancelled else { return }
        task = nil
        onIdle?()
    }

    private func deliver(_ batch: [FeedbackRequest]) async {
        guard let request = batch.first else { return }
        guard request.source == .test || request.integration.map(isIntegrationEnabled) != false else { return }
        let reading = await backlight.getAmbientLightLux()
        guard !Task.isCancelled, request.source == .test || request.integration.map(isIntegrationEnabled) != false else { return }
        let focused = isFocused()
        let foreground = silenceForegroundSound && request.ownerBundleID != nil
            && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == request.ownerBundleID
        let bright = !SmartLightPolicy.shouldPlay(
            enabled: ambientEnabled, lux: reading, threshold: ambientThreshold,
            systemSuppressed: backlight.isBacklightSuppressed())
        let decision = DeliveryDecision.evaluate(profile: request.profile, kind: request.kind,
            hardwareAvailable: backlight.isAvailable, brightRoom: bright, focus: focused, foreground: foreground)
        var reasons = decision.reasons
        if !request.profile.sound { reasons.append("Sound disabled.") }
        if request.profile.hapticDuration == 0 { reasons.append("Haptics disabled.") }
        if batch.count > 1 { reasons.append("Grouped with \(batch.count - 1) nearby completion(s).") }
        let title = batch.count > 1 ? "\(batch.count) jobs finished" : "\(request.subject): \(request.kind.title.lowercased())"
        if notificationsEnabled, request.source != .test {
            if focused { reasons.append("macOS notification silenced by Focus.") }
            else { reasons.append(await notifications.send(title: title, body: batch.count > 1 ? "Open CodexWave for recent activity." : request.detail)) }
        }
        guard !Task.isCancelled else { return }
        if droppedSignals > 0 { reasons.append("Dropped \(droppedSignals) older signal(s) during a burst.") }
        let note = reasons.isEmpty ? "Signal sent with the selected profile." : reasons.joined(separator: " ")
        onStatus?(request.kind, title, note, reading)
        for item in batch where item.record && item.source != .test {
            onRecord?(CompletionRecord(kind: item.kind, source: item.source, detail: item.detail, deliveryNote: note,
                                       integration: item.integration?.rawValue))
        }
        let duration = decision.haptic ? min(10, max(0, request.profile.hapticDuration)) : 0
        if decision.light {
            animator.play(request.profile.pattern, hapticDuration: duration,
                          hapticInterval: request.kind.hapticInterval,
                          intensity: FeedbackPolicy.effectiveIntensity(base: request.profile.intensity, silenced: focused))
        } else {
            animator.cancel(turnOff: bright)
            if duration > 0 { TrackpadHaptics.shared.play(duration: duration, interval: request.kind.hapticInterval) }
        }
        if decision.sound { CompletionSound.play() }
        if !decision.light, duration > 0 {
            let until = Date().addingTimeInterval(duration)
            while Date() < until && !Task.isCancelled && pending.first?.kind.isAttention != true {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            TrackpadHaptics.shared.stop()
        }
    }
}
