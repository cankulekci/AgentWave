import Foundation

/// Row state of a session. Terminal states remove the row and may signal;
/// `unknown` keeps the row without claiming any result.
public enum SessionState: String, Codable, CaseIterable, Sendable {
    case idle
    case running
    case waitingInput = "waiting_input"
    case waitingApproval = "waiting_approval"
    case finishing
    case completed
    case failed
    case cancelled
    case ended
    case unknown

    public var isActive: Bool {
        switch self {
        case .running, .waitingInput, .waitingApproval, .finishing: return true
        default: return false
        }
    }

    public var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled, .ended: return true
        default: return false
        }
    }

    public var title: String {
        switch self {
        case .idle: return "Idle"
        case .running: return "Running"
        case .waitingInput: return "Waiting for input"
        case .waitingApproval: return "Needs approval"
        case .finishing: return "Finishing"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .ended: return "Ended"
        case .unknown: return "Connection lost"
        }
    }

    /// Feedback vocabulary for this state. `nil` means the state is shown but never signalled.
    public var signalKind: SignalKind? {
        switch self {
        case .running, .finishing: return .running
        case .waitingInput: return .input
        case .waitingApproval: return .approval
        case .completed: return .success
        case .failed: return .failure
        case .cancelled: return .cancelled
        case .ended: return .ended
        case .idle, .unknown: return nil
        }
    }

    public init(legacyKind kind: SignalKind) {
        switch kind {
        case .running: self = .running
        case .approval: self = .waitingApproval
        case .input: self = .waitingInput
        case .success: self = .completed
        case .failure: self = .failed
        case .cancelled: self = .cancelled
        case .ended, .skipped: self = .ended
        }
    }
}
