import Foundation

/// The user's keyboard-backlight settings from before CodexWave took manual
/// control. Written before the first change and deleted after a clean restore,
/// so a crash or `kill` mid-effect is repaired on the next launch instead of
/// leaving auto-brightness off and the inactivity timeout at one hour.
struct BacklightRecoveryRecord: Codable, Equatable {
    var autoBrightness: Bool
    var idleDimTime: Double
    var brightness: Float
    var savedAt: Date
}

struct BacklightRecoveryJournal {
    static let fileName = "backlight-recovery.json"
    /// The inactivity timeout earlier versions set during effects. It is not a
    /// value System Settings offers, so finding it without a record means an
    /// earlier version was stopped mid-effect.
    static let legacyOverrideIdleDimTime: Double = 3600

    let url: URL

    init(directory: URL) {
        url = directory.appendingPathComponent(Self.fileName)
    }

    func read() -> BacklightRecoveryRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(BacklightRecoveryRecord.self, from: data)
    }

    /// Keeps the first record: a second effect must not overwrite the user's
    /// real settings with CodexWave's own temporary ones.
    func recordIfAbsent(_ record: BacklightRecoveryRecord) {
        guard read() == nil, let data = try? JSONEncoder().encode(record) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                attributes: [.posixPermissions: 0o700])
        try? data.write(to: url, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func clear() {
        try? FileManager.default.removeItem(at: url)
    }
}
