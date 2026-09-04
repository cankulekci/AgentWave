import AppKit
import SwiftUI
import CodexWaveCore

struct SignalStudioView: View {
    @ObservedObject private var state: AppState

    init(state: AppState) {
        self.state = state
    }

    var body: some View {
        HSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    studioHeader
                    KeyboardSignalPreview(state: state)
                        .signatureSurface()
                    activeRuns
                    signalPalette
                    activityTimeline
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minWidth: 560)

            liveInspector
                .frame(minWidth: 245, idealWidth: 270, maxWidth: 300)
        }
        .frame(minWidth: 840, minHeight: 580)
        .navigationTitle("Signal Studio")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    state.testAnimation()
                } label: {
                    Label("Test Signal", systemImage: "play.fill")
                }

                Button {
                    state.toggleWatching()
                } label: {
                    Label(state.isWatching ? "Pause" : "Resume",
                          systemImage: state.isWatching ? "pause.fill" : "play.fill")
                }
            }

            ToolbarItem(placement: .secondaryAction) {
                if #available(macOS 14.0, *) {
                    SettingsLink {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        .background(WindowLaunchPolicy())
    }

    private var studioHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text("Signal Studio")
                    .font(.system(size: 20, weight: .bold))
                Text("A truthful, local view of agent activity and the signal sent to your keyboard.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer()
            StatusPill(title: studioStatusTitle, systemImage: studioStatusSymbol, color: studioStatusColor)
        }
    }

    private var activeRuns: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Active agents", systemImage: "terminal")

            if state.activeAgentCounts.isEmpty {
                Label("No matching agent process is active", systemImage: "checkmark.circle")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(WatchedAgent.allCases.filter { state.activeAgentCounts[$0, default: 0] > 0 }) { agent in
                        let count = state.activeAgentCounts[agent, default: 0]
                        StatusPill(
                            title: count > 1 ? "\(agent.displayName) ×\(count)" : agent.displayName,
                            systemImage: "waveform",
                            color: .cyan
                        )
                    }
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(.separator.opacity(0.6), lineWidth: 0.5)
        }
    }

    private var signalPalette: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("Signal palette", systemImage: "sparkles")
                Spacer()
                Text("\(Int((state.intensity * 100).rounded()))% intensity")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                ForEach(AnimationPattern.allCases) { pattern in
                    SignalPatternButton(
                        pattern: pattern,
                        isSelected: state.selectedPattern == pattern
                    ) {
                        state.selectedPattern = pattern
                    }
                }
            }

            HStack(spacing: 12) {
                Slider(
                    value: $state.intensity,
                    in: IntensitySetting.minimum...IntensitySetting.maximum,
                    step: 0.05
                ) {
                    Text("Signal intensity")
                }
                Button("Play \(state.selectedPattern.displayName)", systemImage: "play.fill") {
                    state.testAnimation()
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var activityTimeline: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                sectionTitle("Activity", systemImage: "clock.arrow.circlepath")
                Spacer()
                if !state.recent.isEmpty {
                    Button("Clear") {
                        state.clearHistory()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                }
            }

            if state.recent.isEmpty {
                Text("Completion metadata will appear here. Prompts and assistant messages are never stored.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(state.recent.prefix(8).enumerated()), id: \.element.id) { index, record in
                        CompletionRow(record: record)
                            .padding(.vertical, 8)
                        if index < min(7, state.recent.count - 1) {
                            Divider().padding(.leading, 24)
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(.separator.opacity(0.6), lineWidth: 0.5)
        }
    }

    private var liveInspector: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle("Live context", systemImage: "gauge.with.dots.needle.50percent")

            inspectorValue("Monitor", value: state.isWatching ? "Watching" : "Paused", symbol: state.isWatching ? "eye" : "pause")
            inspectorValue("Activity", value: state.activeAgentSummary, symbol: "terminal")
            inspectorValue("Keyboard", value: state.backlight.backend.rawValue, symbol: "keyboard")
            inspectorValue("Ambient", value: ambientValue, symbol: "sun.max")
            inspectorValue("Codex hook", value: hookValue, symbol: "link")

            Divider()

            Toggle("Run glow", isOn: $state.runningGlowEnabled)
                .help("Continuously animate the physical keyboard while an agent runs. Off by default to save energy.")
            Toggle("Smart Light", isOn: $state.ambientLightEnabled)
            Toggle("Sound", isOn: $state.soundEnabled)

            Divider()

            Button {
                state.isMutedNow ? state.clearMute() : state.muteForFifteenMinutes()
            } label: {
                Label(state.isMutedNow ? "End Quiet Mode" : "Quiet for 15 Minutes",
                      systemImage: state.isMutedNow ? "speaker.wave.2" : "speaker.slash")
            }

            Button("Copy Diagnostics") {
                state.copyDiagnostics()
            }

            Spacer()

            Label("Local only · no network requests", systemImage: "lock.shield")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.regularMaterial)
    }

    private func sectionTitle(_ title: String, systemImage: String) -> some View {
        Label(title.uppercased(), systemImage: systemImage)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
    }

    private func inspectorValue(_ label: String, value: String, symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(label, systemImage: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
        }
        .accessibilityElement(children: .combine)
    }

    private var studioStatusTitle: String {
        if !state.isWatching { return "Paused" }
        if state.isMutedNow { return "Quiet" }
        if state.isCodexRunning { return "Running" }
        return state.lastKind?.title ?? "Watching"
    }

    private var studioStatusSymbol: String {
        if !state.isWatching { return "pause.fill" }
        if state.isMutedNow { return "speaker.slash.fill" }
        return SignalVisuals.symbol(for: state.lastKind)
    }

    private var studioStatusColor: Color {
        if !state.isWatching { return .secondary }
        if state.isMutedNow { return .purple }
        return SignalVisuals.color(for: state.lastKind)
    }

    private var ambientValue: String {
        state.hasAmbientReading ? "\(Int(state.currentLux.rounded())) reading" : "Unavailable"
    }

    private var hookValue: String {
        switch state.hookStatus {
        case .installed: return "Installed"
        case .otherNotify: return "Another hook is set"
        case .notInstalled, .missingConfig: return "Not installed"
        }
    }
}

private struct SignalPatternButton: View {
    let pattern: AnimationPattern
    let isSelected: Bool
    let action: () -> Void

    private var iconColor: Color {
        isSelected ? .accentColor : .secondary
    }

    private var backgroundColor: Color {
        isSelected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.035)
    }

    private var borderColor: Color {
        isSelected ? Color.accentColor.opacity(0.45) : Color(nsColor: .separatorColor).opacity(0.5)
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: pattern.symbolName)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(iconColor)
                Text(pattern.displayName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(backgroundColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(borderColor, lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) -> CGSize {
        let result = layout(proposal: proposal, subviews: subviews)
        return result.size
    }

    func placeSubviews(
        in bounds: CGRect,
        proposal: ProposedViewSize,
        subviews: Subviews,
        cache: inout ()
    ) {
        let result = layout(proposal: ProposedViewSize(width: bounds.width, height: proposal.height), subviews: subviews)
        for (index, point) in result.points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func layout(proposal: ProposedViewSize, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        let width = proposal.width ?? 500
        var points: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: width, height: y + rowHeight), points)
    }
}

private struct WindowLaunchPolicy: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            view.window?.isRestorable = false
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.window?.isRestorable = false
    }
}
