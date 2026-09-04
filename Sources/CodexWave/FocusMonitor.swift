import Foundation
import Intents

final class FocusMonitor {
    func requestAuthorizationIfNeeded() {
        let center = INFocusStatusCenter.default
        if center.authorizationStatus == .notDetermined {
            center.requestAuthorization { _ in }
        }
    }

    var isFocused: Bool {
        let center = INFocusStatusCenter.default
        guard center.authorizationStatus == .authorized else { return false }
        return center.focusStatus.isFocused == true
    }
}
