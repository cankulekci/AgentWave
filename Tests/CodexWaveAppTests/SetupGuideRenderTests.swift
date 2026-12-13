import SwiftUI
import XCTest
import CodexWaveAdapters
import CodexWaveCore
@testable import CodexWave

/// Renders sample Agents rows to PNG when CODEXWAVE_RENDER_ROWS_DIR is set (manual design check).
final class SetupGuideRenderTests: XCTestCase {
    @MainActor
    func testRenderSampleRows() throws {
        guard let dir = ProcessInfo.processInfo.environment["CODEXWAVE_RENDER_ROWS_DIR"] else { throw XCTSkip("render only on request") }
        func row(_ id: IntegrationID, _ status: InstallStatus?, host: AdapterHealth? = nil, live: Bool = false) -> IntegrationRow {
            IntegrationRow(id: id, enabled: true, status: status, connection: nil, liveVerifiedAt: live ? Date().addingTimeInterval(-300) : nil,
                           message: "", configuration: status == nil ? nil : "~/.codex/hooks.json", setupNote: nil, developmentBuild: false,
                           host: host.map { HostRowState(health: $0, supportsPairing: id == .t3code) })
        }
        let rows = [row(.codex, .installed), row(.hermes, .installed), row(.claude, .installed, live: true),
                    row(.t3code, nil, host: .installed), row(.orca, nil, host: .connected(since: Date())),
                    row(.agentOrchestrator, nil, host: .installed), row(.pi, .conflict("existing file"))]
        let view = VStack(alignment: .leading, spacing: 14) {
            ForEach(rows) { r in
                IntegrationRowView(row: r, toggle: { _ in }, install: {}, remove: {}, hostAction: r.id.role == .host ? { _ in } : nil)
                Divider()
            }
        }
        .padding(16).frame(width: 560).background(Color(white: 0.12)).environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        let png = try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("agents-rows.png"))
    }
}
