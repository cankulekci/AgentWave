import Foundation
import CodexWaveAdapters
import CodexWaveCore

/// The one thing a user should do next for an integration, given what
/// CodexWave can observe. `command` is text the user types or pastes elsewhere.
struct SetupGuidance: Equatable {
    var text: String
    var command: String?
    var isWarning = false
}

/// Plain-language setup instructions for every integration. Steps describe
/// actions in the other tool that CodexWave cannot (or must not) take on the
/// user's behalf, such as trusting hooks or pairing.
enum SetupGuide {
    private static let firstEvent = "The row shows Live verified after the first real event."

    /// Every step, in order, for the "Setup steps" disclosure.
    static func steps(for id: IntegrationID) -> [String] {
        switch id {
        case .claude:
            return ["Press Install. CodexWave adds its hook commands to ~/.claude/settings.json and keeps your other hooks.",
                    "Restart any Claude Code sessions that were already open.",
                    "Start a task. \(firstEvent)"]
        case .codex:
            return ["Press Install. CodexWave adds its hooks to ~/.codex/hooks.json after your existing ones.",
                    "Open Codex and type /hooks.",
                    "Review each CodexWave hook and trust it. Codex never runs a hook you have not trusted, and asks again if the hook changes.",
                    "Start a turn in Codex. \(firstEvent)"]
        case .pi:
            return ["Press Install. CodexWave writes ~/.pi/agent/extensions/codexwave.ts.",
                    "Run /reload in Pi sessions that were already open, or restart them.",
                    "Start a task. \(firstEvent)"]
        case .omp:
            return ["Press Install. CodexWave writes ~/.omp/agent/extensions/codexwave.ts.",
                    "Restart open OMP sessions.",
                    "Start a task. \(firstEvent)"]
        case .hermes:
            return ["Press Install. CodexWave writes the plugin to ~/.hermes/plugins/codexwave.",
                    "Hermes loads user plugins only after you enable them. Run the command below in Terminal.",
                    "Restart Hermes. If you use the gateway, restart it too with `hermes gateway restart`.",
                    "Start a chat. \(firstEvent)"]
        case .antigravity:
            return ["Press Install. CodexWave adds a `codexwave` entry to ~/.gemini/config/hooks.json.",
                    "Restart open Antigravity (agy) sessions.",
                    "Start a task. Antigravity has no approval event, so approvals are not shown. \(firstEvent)"]
        case .grok:
            return ["Press Install. CodexWave writes ~/.grok/hooks/codexwave.json for the terminal app.",
                    "Start a task in Grok Build Terminal. \(firstEvent)"]
        case .cursor:
            return ["Open Grok Build Desktop.",
                    "Press Install. CodexWave adds its commands to ~/.cursor/hooks.json.",
                    "Restart open sessions if the hooks have not loaded.",
                    "Start an agent task. \(firstEvent)"]
        case .opencode:
            return ["Install OpenCode if you have not.",
                    "Press Install. CodexWave writes ~/.config/opencode/plugins/codexwave.ts.",
                    "Restart OpenCode.",
                    "Start a session. \(firstEvent)"]
        case .t3code:
            return ["Open T3 Code on this Mac and keep it running.",
                    "In T3 Code, open Settings and create a pairing link, then choose Copy link.",
                    "Paste the link here and press Pair. CodexWave keeps the credential in your Keychain and asks only for read access.",
                    "Start a thread in T3 Code. \(firstEvent)"]
        case .orca:
            return ["Open Orca. CodexWave connects automatically while Orca is running; there is nothing to install.",
                    "Add a repository in Orca if it has none, and start an agent in one of its workspace terminals.",
                    "The agent appears here while it works. An open terminal with no agent does not count as work."]
        case .superset:
            return ["Open the Superset desktop app and keep it running.",
                    "Press Connect.",
                    "For exact results, also install the integration of the agent you run inside Superset, for example Claude Code. Superset alone cannot tell success from interruption.",
                    "Start an agent or a chat in Superset. \(firstEvent)"]
        case .paseo:
            return ["Paseo 0.8 or later is required.",
                    "Press Install. CodexWave writes the plugin to ~/.paseo/plugins/codexwave.",
                    "Register it once with the command below, then enable or reload it in Paseo's Settings → Plugins.",
                    "Start an agent in Paseo. \(firstEvent)"]
        case .agentOrchestrator:
            return ["Open the Agent Orchestrator app. It starts the local service CodexWave reads from; nothing is installed.",
                    "Switch Agent Orchestrator on here. CodexWave connects automatically and reconnects when the service restarts.",
                    "Start or message a session. Agent Orchestrator does not report whether a turn succeeded, so finished turns show as Ended."]
        }
    }

    /// A command the user runs themselves, if the integration needs one.
    static func command(for id: IntegrationID) -> String? {
        switch id {
        case .codex: return "/hooks"
        case .hermes: return "hermes plugins enable codexwave"
        case .paseo: return "paseo plugin install ~/.paseo/plugins/codexwave"
        case .pi: return "/reload"
        default: return nil
        }
    }

    /// What to do after the files are in place, until the first event arrives.
    private static func afterInstall(_ id: IntegrationID) -> SetupGuidance {
        switch id {
        case .claude: return SetupGuidance(text: "Restart open Claude Code sessions, then start a task.")
        case .codex: return SetupGuidance(text: "Open Codex, type /hooks, and trust the CodexWave hooks. Codex does not run them until you do.", command: "/hooks")
        case .pi: return SetupGuidance(text: "Run /reload in open Pi sessions, then start a task.", command: "/reload")
        case .omp: return SetupGuidance(text: "Restart open OMP sessions, then start a task.")
        case .hermes: return SetupGuidance(text: "Enable the plugin in Terminal, then restart Hermes and start a chat.", command: "hermes plugins enable codexwave")
        case .antigravity: return SetupGuidance(text: "Restart open Antigravity sessions, then start a task.")
        case .grok: return SetupGuidance(text: "Start a task in Grok Build Terminal.")
        case .cursor: return SetupGuidance(text: "Start a task in Grok Build Desktop.")
        case .opencode: return SetupGuidance(text: "Restart OpenCode, then start a session.")
        case .paseo: return SetupGuidance(text: "Register the plugin in Terminal, then enable it in Paseo's Settings → Plugins.", command: "paseo plugin install ~/.paseo/plugins/codexwave")
        case .t3code, .orca, .superset, .agentOrchestrator: return SetupGuidance(text: "Start an agent in \(id.displayName).")
        }
    }

    /// The single next step for the row's current state, or nil when nothing is left to do.
    static func guidance(for row: IntegrationRow) -> SetupGuidance? {
        if row.liveVerifiedAt != nil {
            return row.enabled ? nil : SetupGuidance(text: "Switch on to show these sessions and signal their results.")
        }
        if let status = row.status {
            switch status {
            case .notInstalled:
                if row.developmentBuild {
                    return SetupGuidance(text: "Install CodexWave in Applications first; hooks installed from a development build stop working when it is removed.", isWarning: true)
                }
                switch row.id {
                case .cursor: return SetupGuidance(text: "Press Install to monitor Grok Build Desktop.")
                case .opencode: return SetupGuidance(text: "Press Install. OpenCode must be installed for events to arrive.")
                case .paseo: return SetupGuidance(text: "Press Install, then register the plugin with Paseo (requires Paseo 0.8 or later).")
                default: return SetupGuidance(text: "Press Install.")
                }
            case .needsUpdate:
                var next = afterInstall(row.id)
                next.text = "Press Update to point the integration at this copy of CodexWave. Then: " + next.text
                return next
            case .conflict:
                let place = row.configuration ?? "its configuration file"
                return SetupGuidance(text: "\(place) contains something CodexWave does not manage. Move or rename it, then press Install.", isWarning: true)
            case .unavailable(let reason):
                return SetupGuidance(text: "Unavailable: \(reason).", isWarning: true)
            case .installed:
                if !row.enabled { return SetupGuidance(text: "Installed. Switch on to show these sessions and signal their results.") }
                return afterInstall(row.id)
            }
        }
        guard let host = row.host else { return nil }
        switch host.health {
        case .notInstalled:
            return SetupGuidance(text: "\(row.id.displayName) is not installed on this Mac.")
        case .installed:
            if !row.enabled { return SetupGuidance(text: "Switch on to connect to \(row.id.displayName).") }
            switch row.id {
            case .t3code: return SetupGuidance(text: "In T3 Code, open Settings, create a pairing link, choose Copy link, paste it here, and press Pair.")
            case .orca: return SetupGuidance(text: "Open Orca. CodexWave connects while it is running.")
            case .agentOrchestrator: return SetupGuidance(text: "Open the Agent Orchestrator app to start its local service. CodexWave connects automatically.")
            case .superset: return SetupGuidance(text: "Open Superset, then press Connect.")
            default: return SetupGuidance(text: "Open \(row.id.displayName).")
            }
        case .connecting:
            return nil
        case .connected:
            switch row.id {
            case .orca: return SetupGuidance(text: "Connected. Start an agent in an Orca workspace; Orca needs at least one repository.")
            case .agentOrchestrator: return SetupGuidance(text: "Connected. Start or message a session. Finished turns show as Ended because Agent Orchestrator does not report success.")
            case .superset: return SetupGuidance(text: "Connected. For exact results, also install the integration of the agent you run inside Superset.")
            default: return SetupGuidance(text: "Connected. Start an agent in \(row.id.displayName).")
            }
        case .failed:
            return SetupGuidance(text: row.id == .t3code
                                 ? "Pairing may have expired. Create a new pairing link in T3 Code and press Pair again."
                                 : "Make sure \(row.id.displayName) is running; CodexWave retries automatically.", isWarning: true)
        case .incompatible:
            return SetupGuidance(text: "Update \(row.id.displayName) and CodexWave to versions that support each other. See Usage for supported versions.", isWarning: true)
        }
    }
}
