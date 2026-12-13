<p align="center">
  <img src="Resources/AppIcon.iconset/icon_128x128@2x.png" alt="CodexWave app icon" width="96" height="96">
</p>

<h1 align="center">AgentWave</h1>

<p align="center"><strong>Know when your coding agents need you.</strong></p>

<p align="center">
  <a href="https://github.com/cankulekci/AgentWave/releases"><strong>Downloads</strong></a> ·
  <a href="#install">Install from source</a> ·
  <a href="docs/usage.md">User guide</a>
</p>

<p align="center">macOS 14+ · Apple silicon and Intel · MIT</p>

CodexWave sits in your Mac’s menu bar. It tracks local coding-agent sessions and can pulse your keyboard backlight when work finishes or needs your attention. Trackpad haptics, sound, and macOS notifications are optional.

- **See what’s running.** Follow sessions by tool, project, elapsed time, and status. Sessions inside supported hosts include the host name.
- **Catch requests.** See pending approvals and input requests, with optional reminders. Use **Show App** to bring an identified source app to the front.
- **Choose how you’re notified.** Set light, haptics, sound, and notification preferences by integration and event.

## Install

Get packaged builds from [AgentWave on GitHub Releases](https://github.com/cankulekci/AgentWave/releases).

Build from source with **macOS 14 or later**, **Swift 5.9 or later**, and **Xcode Command Line Tools**:

```sh
git clone https://github.com/cankulekci/AgentWave.git
cd AgentWave
./build-app.sh --install
open /Applications/CodexWave.app
```

The script builds for your Mac, signs the app locally, and installs it in Applications. Add `--universal` to build for both Apple silicon and Intel. Maintainer packaging instructions are in [Releasing](docs/releasing.md).

## Get started

Open CodexWave from the menu bar and choose **Settings**.

1. In **Signals**, choose a pattern and press **Test**.
2. In **Agents**, switch on the tools you use and press **Install** (or **Pair**) on each row. The row shows the events the integration can report and turns to **Live verified** after a real session has been observed.
3. In **Profiles**, customize feedback by integration and event. In **Activity**, enable notifications, approval reminders, or completion grouping.

Monitoring can be paused from the menu. Continuous keyboard animation is off by default. Ambient-light protection is on by default, with a 150 lux app threshold; this is not a documented Apple threshold.

## Supported tools

Agents run work directly. Hosts run agents on your behalf; a host's switch governs every session inside it.

| Tool | Activity source | Reports | Setup |
| --- | --- | --- | --- |
| Claude Code | Hooks in `~/.claude/settings.json`; `claude -p` runs by process | start, result, approval, input, sub-agents | **Agents → Claude Code → Install**, then restart open sessions |
| Codex | Hooks in `~/.codex/hooks.json`; `codex exec`/`review` by process | start, result, cancel, approval, sub-agents | **Install**, then run `/hooks` in Codex to trust the hook |
| Pi | Extension `~/.pi/agent/extensions/codexwave.ts` | start, result, cancel | **Install**, then `/reload` in open Pi sessions |
| OMP | Extension `~/.omp/agent/extensions/codexwave.ts`; `omp -p` by process | start, result, sub-agents | **Install**, then reload OMP |
| Hermes | Plugin `~/.hermes/plugins/codexwave/` (CLI and gateway) | start, result, approval, sub-agents | **Install**, then restart Hermes |
| Antigravity | Hooks in `~/.gemini/config/hooks.json`; `agy -p` by process | start, result | **Install** |
| Grok Build Terminal | Hooks in `~/.grok/hooks/codexwave.json`; `grok -p` by process | start, result, approval, sub-agents; cancellation on versions that send `StopCancelled` | **Install**, then start a terminal task |
| Grok Build Desktop | Hooks in `~/.cursor/hooks.json` | start, result, cancel | **Install**, then start a desktop task |
| OpenCode | Plugin `~/.config/opencode/plugins/codexwave.ts` (V1 and V2); `opencode run` by process | start, result, approval, sub-agents | **Install**, then restart OpenCode |
| T3 Code | Local orchestration API with pairing | start, result, approval | **Pair** with the code shown by T3 Code |
| Orca | `orca worktree ps --json` while the Orca app runs | start, approval, cancel | Switch on; Orca must be running |
| Superset | Local host API and native chat | start, result | **Connect** |
| Paseo | Daemon plugin `paseo-plugin.json` + `index.server.ts` | start, result, approval, cancel | **Install**, then enable the plugin in Paseo |
| Agent Orchestrator | Local REST and event stream | start, result, input | **Connect** |

An open, idle terminal or window does not count as running work. Process tracking reports **Ended** when a process exits; it cannot determine whether that run succeeded. Integrations provide the specific result. See [Usage](docs/usage.md) for status meanings and per-tool notes.

## Updates

Choose **Check for Updates…** in the menu, or open **Settings → Updates**. CodexWave can check daily and lets you choose when to install and restart.

Updates use public GitHub downloads and require no account or token. [Sparkle](https://sparkle-project.org) verifies the Ed25519 signatures on the feed and archives. See [Updates](docs/updates.md) for publication and preview signing details.

## Hardware

Keyboard effects require a MacBook with a backlit built-in keyboard. External keyboards and per-key lighting are not supported. Haptics require a compatible trackpad; sound and notifications can be used without keyboard lighting.

Keyboard brightness uses Apple's private `CoreBrightness` framework. Support depends on the Mac model and macOS version, and a system update may break it. The app runs without App Sandbox.

## Privacy

Activity monitoring runs locally, without analytics. GitHub is contacted for update checks and downloads; agent activity is not sent with those requests. CodexWave keeps preferences, active-session metadata, and the three most recent signal records. Conversation identifiers are stored as salted hashes. Prompts, assistant responses, tool input and output, and full project paths are not stored.

Agent integrations are optional and removable from Settings. [Privacy](PRIVACY.md) describes the files they use and how to remove local data.

## Contributing

Bug reports, hardware test results, and focused pull requests are welcome. Start with [Contributing](CONTRIBUTING.md); use the [security policy](SECURITY.md) for vulnerability reports.

Licensed under the [MIT License](LICENSE). Sparkle's [license and third-party notices](Resources/Sparkle-LICENSE.txt) are included with the app.
