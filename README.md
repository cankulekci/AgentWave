<p align="center">
  <img src="Resources/AppIcon.iconset/icon_128x128@2x.png" alt="CodexWave icon" width="112" height="112">
</p>

<h1 align="center">CodexWave</h1>

<p align="center">Local coding-agent activity, keyboard light, and haptic feedback.</p>

<p align="center">
  macOS 14+ · Swift · MIT<br>
  <a href="#install">Install</a> ·
  <a href="docs/usage.md">Usage</a> ·
  <a href="CONTRIBUTING.md">Contribute</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

CodexWave follows local coding agents from the macOS menu bar. It can pulse your MacBook's keyboard backlight when work ends, with optional trackpad haptics, sound, and desktop notifications.

- **Follow each session.** See the agent, project-folder name when available, elapsed time, and status. Multiple runs appear separately.
- **Choose your signals.** Set a keyboard pattern and intensity, or create profiles for individual agents and events.
- **Catch approval requests.** The Claude integration keeps pending requests visible, with optional reminders until work resumes or you mute them.
- **Watch builds and scripts.** Run a terminal command through `codexwave run` to get the same feedback when it finishes.

## Version status

As of 7 September 2026, `main` and the latest downloadable GitHub preview are **1.4.1 (build 15)**. **1.4.3 (build 17)** is a local development build; its app changes have not been merged into `main` or published as a GitHub release. Cloning this repository currently builds 1.4.1.

| Version | Update access | Keyboard-light protection |
| --- | --- | --- |
| 1.4.1 · GitHub preview | Requires access to this private repository through GitHub CLI or a saved token | Optional ambient-light filter, off by default |
| 1.4.3 · Unreleased development build | Uses public URLs without credentials; online updates are unavailable while the repository is private | Enabled by default for new settings, with a 150 lux app threshold; also covers running waves, tests, previews, and approval lights |

The 150 lux threshold is a CodexWave default, not a documented Apple threshold. Existing ambient-light preferences are preserved. Preview update signatures use Ed25519; they do not mean the app is Apple-notarized. See the [changelog](CHANGELOG.md) for the unpublished changes.

## Install

This repository is private. Cloning and downloading its previews require repository access.

Build from source with **macOS 14 or later**, **Swift 5.9 or later**, and **Xcode Command Line Tools**:

```sh
git clone https://github.com/cankulekci/CodexWave.git
cd CodexWave
./build-app.sh --install
open /Applications/CodexWave.app
```

The script builds for your Mac, signs the app locally, and installs it in Applications. Add `--universal` to build for both Apple silicon and Intel. Maintainer packaging instructions are in [Releasing](docs/releasing.md).

## Get started

Open CodexWave from the menu bar and choose **Settings**.

1. In **Signals**, choose a pattern and press **Test**.
2. In **Agents**, choose which agents to watch. Install the Pi or Claude integration for interactive sessions, or the Codex hook for turn-completion signals.
3. In **Profiles**, customize feedback by agent and event. In **Activity**, enable notifications, approval reminders, or completion grouping.

Monitoring can be paused from the menu. In 1.4.1, continuous keyboard animation and the ambient-light filter are off by default.

## Supported agents

| Agent | Activity source | Setup |
| --- | --- | --- |
| Codex | `codex exec` and `codex review`; interactive turn completion through the optional hook | **Agents → Codex turn hook** for interactive completion |
| Claude Code | `claude -p` and `claude ultrareview`; interactive turns, approvals, and API failures through hooks | **Agents → Claude activity integration** for interactive sessions |
| Pi | Interactive turn start and completion through its extension | **Agents → Pi activity integration** |
| OMP | `omp -p` and `omp commit` | Automatic |
| Antigravity | `agy -p` | Automatic |
| Grok | `grok -p` | Automatic |
| Cursor Agent | `cursor-agent -p` | Automatic |
| OpenCode | `opencode run` and `opencode2 run` | Automatic |
| Terminal commands | Start and exit status from `codexwave run -- <command>` | **Activity → Install Command Helper** |

An open, idle agent terminal does not count as running work. Process tracking reports **Ended** when a process exits; it cannot determine whether that run succeeded. Hooks and the command helper provide more specific results. See [Usage](docs/usage.md) for integration setup and status meanings.

### Terminal commands

After installing the command helper, make sure `~/.local/bin` is on your `PATH`:

```sh
codexwave run -- swift test
codexwave run -- /bin/sh -c 'make build && make check'
```

Input, output, arguments, and exit status pass through to your terminal. Command text and output are not saved.

## Updates

Choose **Check for Updates…** in the menu, or open **Settings → Updates**. CodexWave can check daily and lets you choose when to install and restart.

The 1.4.1 channel uses this private GitHub repository. It works with an existing GitHub CLI sign-in, or a repository token saved in Keychain. Update feeds and archives are signed with Ed25519 and verified by [Sparkle](https://sparkle-project.org). These private previews are not Apple-notarized releases. See [Updates](docs/updates.md) for setup and publication.

The unreleased 1.4.3 build removes update sign-in. Its public URLs cannot serve updates while this repository remains private.

## Hardware

Keyboard effects require a MacBook with a backlit built-in keyboard. External keyboards and per-key lighting are not supported. Haptics require a compatible trackpad; sound and notifications can be used without keyboard lighting.

Keyboard brightness uses Apple's private `CoreBrightness` framework. Support depends on the Mac model and macOS version, and a system update may break it. The app runs without App Sandbox.

## Privacy

Activity monitoring runs locally, without analytics. GitHub is contacted for update checks and downloads; agent activity is not sent with those requests. CodexWave keeps preferences, active-session metadata, and the three most recent signal records. Prompts, assistant responses, full project paths, and command output are not stored.

Agent integrations are optional and removable from Settings. [Privacy](PRIVACY.md) describes the files they use and how to remove local data.

## Contributing

Bug reports, hardware test results, and focused pull requests are welcome. Start with [Contributing](CONTRIBUTING.md); use the [security policy](SECURITY.md) for vulnerability reports.

Licensed under the [MIT License](LICENSE). Sparkle's [license and third-party notices](Resources/Sparkle-LICENSE.txt) are included with the app.
