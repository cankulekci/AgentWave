import CodexWaveCore
import CodexWaveTestSupport
import Foundation
import XCTest
@testable import CodexWaveAdapters

/// Per-test salt directory so hashes are reproducible within a test and never
/// touch the real mailbox.
final class TemporarySalt {
    let directory: URL
    let hasher: HostIdentityHasher

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("codexwave-adapters-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        hasher = try HostIdentityHasher(directory: directory)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

extension CodexNotifyEvent {
    /// Every string the event carries, for leak assertions.
    var allStrings: [String] {
        [type, integration.rawValue, engine?.rawValue, hostIntegration?.rawValue, instance, session, engineSession, turn, parent,
         requestID, project, summary, ownerBundleID].compactMap { $0 }
    }
}

func assertHashed(_ value: String?, file: StaticString = #filePath, line: UInt = #line) {
    guard let value else { return XCTFail("missing identifier", file: file, line: line) }
    XCTAssertTrue(IdentityHash.isHashed(value), "\(value) is not a 16-hex hash", file: file, line: line)
}

func assertNoLeak(_ events: [CodexNotifyEvent], of secrets: [String], file: StaticString = #filePath, line: UInt = #line) {
    for event in events {
        for text in event.allStrings {
            for secret in secrets {
                XCTAssertFalse(text.contains(secret), "event leaked \(secret) in \(text)", file: file, line: line)
            }
        }
    }
}

/// Collects adapter output on the main actor.
@MainActor
final class AdapterSink {
    var events: [CodexNotifyEvent] = []
    var snapshots: [[CodexNotifyEvent]] = []
    var losses = 0
    var healths: [AdapterHealth] = []

    func attach(_ adapter: some IntegrationAdapter) {
        adapter.onEvent = { [weak self] in self?.events.append($0) }
        adapter.onSnapshot = { [weak self] in self?.snapshots.append($0) }
        adapter.onConnectionLost = { [weak self] in self?.losses += 1 }
        adapter.onHealth = { [weak self] in self?.healths.append($0) }
    }

    var all: [CodexNotifyEvent] { snapshots.flatMap { $0 } + events }
}

func json(_ object: Any) -> String {
    String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
}

@MainActor
func assertProbe(_ adapter: some IntegrationAdapter, _ expected: AdapterHealth, _ message: String = "",
                 file: StaticString = #filePath, line: UInt = #line) async {
    let health = await adapter.probe()
    XCTAssertEqual(health, expected, message, file: file, line: line)
}
