import AppKit

enum CompletionSound {
    static func play() {
        NSSound(named: NSSound.Name("Tink"))?.play()
    }
}
