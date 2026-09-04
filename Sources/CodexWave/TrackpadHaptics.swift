import AppKit
import Foundation

/// Force Touch trackpad buzz: repeated haptic ticks ("ditditdit").
/// Mac trackpads cannot do a phone-style continuous rumble — this is the real actuator.
@MainActor
final class TrackpadHaptics {
    static let shared = TrackpadHaptics()

    private var generation: UInt64 = 0
    private var task: Task<Void, Never>?

    func play(duration: TimeInterval = 3.0, interval: TimeInterval = 0.07) {
        guard duration > 0 else {
            stop()
            return
        }
        generation &+= 1
        let gen = generation
        task?.cancel()
        task = Task { @MainActor in
            let performer = NSHapticFeedbackManager.defaultPerformer
            let ticks = max(1, Int((duration / interval).rounded(.down)))
            for _ in 0..<ticks {
                guard gen == self.generation, !Task.isCancelled else { return }
                performer.perform(.generic, performanceTime: .now)
                try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            }
        }
    }

    func stop() {
        generation &+= 1
        task?.cancel()
        task = nil
    }
}
