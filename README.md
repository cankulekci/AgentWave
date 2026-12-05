<p align="center">
  <img src="Resources/AppIcon.iconset/icon_128x128@2x.png" alt="CodexWave app icon" width="96" height="96">
</p>

<h1 align="center">AgentWave</h1>

<p align="center"><strong>Know when your coding agents need you.</strong></p>

<p align="center">
  <a href="https://github.com/cankulekci/AgentWave/releases"><strong>Download for macOS</strong></a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="docs/usage.md">User guide</a>
</p>

<p align="center">macOS 14+ · Apple silicon and Intel · MIT</p>

CodexWave sits in your Mac’s menu bar. It tracks local coding-agent sessions and can pulse your keyboard backlight when work finishes. Trackpad haptics, sound, and macOS notifications are optional.

- **See what’s running.** Find the agent, project folder when available, elapsed time, and result in one menu.
- **Catch approvals.** Claude Code’s hook keeps permission requests visible and can remind you while work is waiting.
- **Choose how you’re notified.** Set a light pattern and intensity, or use profiles for individual agents and events.

## Install

1. Download the macOS ZIP from [Releases](https://github.com/cankulekci/AgentWave/releases).
2. Unzip it, move **CodexWave.app** to **Applications**, and open it.
3. Click the menu bar icon, choose **Settings → Signals**, and use **Test** to try a signal.

Release pages include the checksums and signing details. See the [update guide](docs/updates.md) for in-app updates.

### Build from source

Use Swift 5.9 or later and Xcode Command Line Tools.

```sh
git clone https://github.com/cankulekci/AgentWave.git
cd AgentWave
./build-app.sh --install
open /Applications/CodexWave.app
```

The script builds for your Mac, signs the app locally, and installs it. Add `--universal` to build for both Apple silicon and Intel.

## Supported agents

| Work | How it appears |
| --- | --- |
| Codex | `codex exec` and `codex review` are tracked automatically. Turn on **Codex turn hook** for interactive completion signals. |
| Claude Code | `claude -p` and `claude ultrareview` are tracked automatically. Install the **Claude activity integration** for interactive turns, approvals, and API failures. |
| Pi | Install the **Pi activity integration** for interactive turns. |
| Other CLI runs | OMP, Antigravity, Grok Build Terminal, and OpenCode have automatic tracking for supported one-shot commands. |
| Builds and scripts | Install the command helper in **Settings → Activity** and run a command with `codexwave run -- <command>`. |

A process that exits without reporting a result shows **Ended**. See the [user guide](docs/usage.md) for supported commands, setup steps, and status meanings.

## Hardware and privacy

Keyboard effects use the built-in backlit keyboard on supported MacBooks. They depend on Apple’s private `CoreBrightness` framework, so support varies by Mac and macOS version. Choose sound or notifications on a Mac without keyboard lighting.

Activity monitoring runs locally with no analytics. CodexWave keeps preferences, activity metadata, and the three most recent signals. See the [privacy policy](PRIVACY.md) for details.

[Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [Packaging](docs/releasing.md) · [MIT license](LICENSE)
