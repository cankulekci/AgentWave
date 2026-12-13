import AppKit
import SwiftUI
import CodexWaveAdapters
import CodexWaveCore

typealias HostSetupAction = SetupAction

/// One integration in the Agents pane: switch, status, capabilities, and the
/// single setup action that applies to its current state.
struct IntegrationRowView: View {
    let row: IntegrationRow
    let toggle: (Bool) -> Void
    let install: () -> Void
    let remove: () -> Void
    var hostAction: ((HostSetupAction) -> Void)? = nil
    @State private var pairingCode = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(get: { row.enabled }, set: toggle)) {
                HStack(spacing: 8) {
                    Text(row.id.settingsLabel)
                    statusPill
                }
            }
            HStack(spacing: 4) {
                ForEach(row.id.capabilities.labels, id: \.self) { label in
                    Text(label)
                        .font(.caption2)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(Color.secondary.opacity(0.15)))
                }
            }
            if let configuration = row.configuration {
                HStack(spacing: 8) {
                    Text(configuration).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    Spacer(minLength: 4)
                    action
                }
            }
            if let host = row.host {
                hostControls(host)
            }
            if !row.message.isEmpty {
                Text(row.message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            if let next = SetupGuide.guidance(for: row) {
                nextStep(next)
            }
            DisclosureGroup("Setup steps") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(SetupGuide.steps(for: row.id).enumerated()), id: \.offset) { index, step in
                        Text("\(index + 1). \(step)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let command = SetupGuide.command(for: row.id) {
                        commandLine(command)
                    }
                }
                .padding(.top, 2)
            }
            .font(.caption)
        }
        .padding(.vertical, 2)
    }

    private func nextStep(_ next: SetupGuidance) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label {
                Text(next.text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: next.isWarning ? "exclamationmark.triangle" : "arrow.right.circle")
            }
            .font(.caption)
            .foregroundStyle(next.isWarning ? AppAppearance.warning : AppAppearance.accent)
            .accessibilityLabel("Next step: \(next.text)")
            if let command = next.command {
                commandLine(command)
            }
        }
    }

    private func commandLine(_ command: String) -> some View {
        HStack(spacing: 6) {
            Text(command)
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.12)))
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(command, forType: .string)
            }
            .controlSize(.mini)
            .accessibilityLabel("Copy \(command)")
        }
    }

    @ViewBuilder
    private func hostControls(_ host: HostRowState) -> some View {
        HStack(spacing: 8) {
            switch host.health {
            case .connected:
                Button("Disconnect", action: { hostAction?(.disconnect) }).controlSize(.small)
            case .installed, .failed, .connecting:
                if host.supportsPairing {
                    TextField("Pairing link from T3 Code", text: $pairingCode).textFieldStyle(.roundedBorder).frame(maxWidth: 160)
                    Button("Pair") { hostAction?(.pair(code: pairingCode)); pairingCode = "" }
                        .controlSize(.small).disabled(pairingCode.isEmpty)
                } else {
                    Button("Connect", action: { hostAction?(.connect) }).controlSize(.small)
                }
            case .notInstalled, .incompatible:
                EmptyView()
            }
            if host.supportsPairing, host.health != .notInstalled {
                Button("Forget", role: .destructive, action: { hostAction?(.forget) }).controlSize(.small)
            }
        }
    }

    private var statusPill: some View {
        Text(row.statusTitle)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(pillColor.opacity(0.18)))
            .foregroundStyle(pillColor)
    }

    private var pillColor: Color {
        if row.liveVerifiedAt != nil { return AppAppearance.success }
        if let host = row.host {
            switch host.health {
            case .connected: return AppAppearance.accent
            case .failed, .incompatible: return AppAppearance.failure
            case .connecting: return AppAppearance.warning
            case .installed, .notInstalled: return AppAppearance.secondaryText
            }
        }
        switch row.status {
        case .installed: return AppAppearance.accent
        case .needsUpdate: return AppAppearance.warning
        case .conflict, .unavailable: return AppAppearance.failure
        case .notInstalled, nil: return AppAppearance.secondaryText
        }
    }

    @ViewBuilder
    private var action: some View {
        switch row.status {
        case .installed:
            Button("Remove", role: .destructive, action: remove).controlSize(.small)
        case .needsUpdate:
            HStack(spacing: 6) {
                Button("Update", action: install).controlSize(.small)
                Button("Remove", role: .destructive, action: remove).controlSize(.small)
            }
        case .notInstalled:
            Button("Install", action: install).controlSize(.small)
        case .conflict, .unavailable, nil:
            EmptyView()
        }
    }
}
