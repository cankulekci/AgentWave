# Changelog

See [GitHub Releases](https://github.com/cankulekci/AgentWave/releases) for published builds. The changes from internal builds 1.4.2 through 1.4.8 are included in 1.5.0.

## 1.5.0 (build 23)

### Added

- Fourteen native integrations cover Claude Code, Codex, Pi, OMP, Hermes, Antigravity, Grok Build Desktop and Terminal, OpenCode, and the hosts T3 Code, Orca, Superset, Paseo, and Agent Orchestrator. Each row in **Settings → Agents** shows its install or connection status, the events it can report, and whether a real session has been observed ("Live verified").
- Sessions are identified by the tool's own conversation identifier, so several conversations inside one process, host, or daemon are tracked separately. Approvals are tracked per request; resolving one leaves the others waiting.
- New states and signals: **Waiting for input**, **Cancelled**, **Finishing** (a stop hook may continue the turn), and **Connection lost** for hosts. Profiles can customize the new Cancelled and Waiting-for-input events.
- Host attribution: sessions that run inside a host app appear as "Host · Agent · project" and are governed by the host's switch.
- The event helper accepts `event --source <integration>` with the hook payload on standard input; CodexWave's own plugins send metadata the same way, so working-directory paths no longer appear in process listings.
- Mailbox schema 2: native identifiers are stored as salted hashes; unknown event names are rejected instead of guessed.
- Every row in **Settings → Agents** shows the next step to finish setup and a **Setup steps** list. Steps that happen in another tool, such as trusting Codex hooks with `/hooks`, pairing T3 Code, enabling the Hermes plugin, or registering the Paseo plugin, are spelled out with a copyable command.
- T3 Code pairing accepts the full pairing link from **Copy link** as well as the bare token.

### Changed

- Claude Code and Codex turns that end normally are recorded as **Completed**; **Ended** is reserved for a process that exited without reporting a result.
- Codex activity now comes from `~/.codex/hooks.json`. The root `notify` setting in `config.toml` is left to whichever tool owns it; CodexWave's own legacy entry can still be removed from Settings.
- Hook ownership is recognized by the helper's path inside any `CodexWave.app`, so moving the app no longer orphans installed hooks.
- Installing hooks from a development build is refused in release builds; install the app in Applications first.

### Fixed

- Pending approvals and input requests from sub-agents appear in the menu even when their parent is visible. Sub-agent counts follow the correct parent, and child completions stay quiet.
- Approval and input signals interrupt lower-priority feedback without waiting for the completion grouping window.
- Grok Build Desktop now uses passive lifecycle hooks. Updating the integration removes CodexWave's earlier `subagentStart` permission hook and preserves other hooks. Terminal sessions report through the terminal integration even when Grok Build also loads the desktop hooks file.
- Keyboard settings could stay changed after CodexWave was stopped mid-effect (for example by `pkill` or an update): auto-brightness off and the keyboard's inactivity timeout at one hour. CodexWave now saves the original settings before an effect, restores them on the next launch if the effect never finished, and hands the light back before exiting on SIGTERM, SIGINT, or SIGHUP. If an earlier version already left the timeout at one hour, **Settings → Signals** explains how to choose it again.
- An approval or input signal no longer makes the keyboard flash back to its normal level before the new effect starts; it continues from the current level.
- Stopping an effect fades back to your level instead of jumping.
- Effects are drawn at 60 frames per second off the main thread, so a busy interface no longer makes the light stutter, and each effect starts from the level the light is actually at.
- Pulses rise without a first-frame flash, the approval wave no longer shows a kink where its swell and echo meet, and the running glow is a continuous, slower breath instead of dipping to dark every eight seconds.

### Removed

- The terminal command helper (`codexwave run`), the **Install Command Helper** button, and the `~/.local/bin/codexwave` link. CodexWave removes its own link on launch and leaves any other file at that path unchanged. Saved selections, profiles, and history entries for the retired Command agent are dropped.

## 1.4.8 (local development)

### Changed

- Settings tabs use the standard segmented control without an additional glass container or its inner padding.

## 1.4.7 (local development)

### Fixed

- The menu's Settings button activates CodexWave before opening Settings so the window comes forward when another app is active.

## 1.4.6 (local development)

### Fixed

- The menu has an explicit height capped at 560 points and the available screen height, preventing its content from collapsing to only the footer. Activity and controls scroll while Settings and Quit remain visible.

## 1.4.5 (local development)

### Changed

- The menu and settings use a fixed dark appearance. Settings navigation uses Liquid Glass on macOS 26 and later, with a standard material on older supported systems.
- Pending approvals and running sessions appear before signal controls. Long activity labels wrap, and the menu scrolls when it exceeds the available screen height.
- Settings can be resized. Signal labels, status colors, and accessibility values are clearer.
- Profile preview text now describes the ambient-light and Focus protections it actually uses.

## 1.4.4 — Unreleased

### Fixed

- Removing the Codex integration now requires an exact helper command match. Mentions in other commands or comments no longer count as ownership.
- Event input, file reads, mailbox storage, and feedback queues have explicit limits. Approval signals take priority during bursts.
- Local publishing builds the verified commit in a fresh detached worktree, excluding stale local binaries and removing publishing credentials from the build environment.
- The mailbox fallback remains under the user's Library/Application Support folder.

## 1.4.3 — Unreleased

### Fixed

- Running keyboard waves, tests, previews, and approval lights now respect ambient-light protection and macOS suppression.
- Active keyboard effects stop when the room brightens, returning control to macOS. Missing sensor readings pause protected effects.
- Local-install termination now exits through AppKit so temporary automatic-brightness overrides are restored.
- Added current lux readings and protection warnings. New installs use a 150 lux app default; this is not a verified Apple threshold. Existing custom settings are preserved.

## 1.4.2 — Unreleased

### Changed

- Software updates use public GitHub URLs without account access or tokens.
- Removed update sign-in settings and GitHub CLI credential loading.
- The publication workflow works before and after the repository becomes public.

## 1.4.1 — Private preview

### Fixed

- Private update checks use GitHub’s raw-file host, which accepts Sparkle’s feed media type.

## 1.4.0 — Private preview

### Added

- A private GitHub update channel using Sparkle, signed feeds and archives, daily checks, and install/relaunch controls.
- GitHub CLI sign-in and optional Keychain token storage for update access.
- A private update publication workflow that requires passing CI on the current main commit.

- Separate sessions with project labels, elapsed time, and status for simultaneous agent runs.
- Claude Code integration for interactive turns, permission requests, and API failures.
- Pi integration for interactive turn activity, with session restoration after app restart.
- Signal profiles by agent and event, with presets and previews.
- Optional macOS notifications, approval reminders, foreground sound suppression, and grouping of nearby completions.
- `codexwave run` for terminal commands, preserving input, output, arguments, exit status, and interruption signals.
- Last signal details to explain filtered or unavailable feedback.
- A dedicated Settings window and a local build-and-run script.
- Universal DMG packaging, a signed and notarized release workflow, and launch checks on macOS 14 and 15 across Apple silicon and Intel.

### Changed

- Process tracking recognizes explicit one-shot runs and ignores idle interactive terminals and persistent services. OpenCode v2's `opencode2` executable is recognized.
- Process exit is shown as Ended when no result is available.
- Session restoration checks process birth identity to avoid stale activity after crashes or PID reuse.
- Hook events retain only activity metadata. Temporary events are consumed and deleted; active state is retained until the session settles.
- The Codex hook saves an existing notify assignment before replacement and restores it on removal.
- The menu shows active sessions above recent signals and retains three history records.
- Settings uses a shared appearance across its section selector and forms.
- Wave is the default keyboard pattern, with longer transitions and stronger contrast.
- The minimum macOS version is 14. Local installation validates a staged replacement before updating Applications.

### Fixed

- A Swift 5.10 compilation error in the process-watching timer.

### Removed

- The Signal Studio window and its duplicate controls.
- The separate 15-minute quiet mode; monitoring can be paused from the menu.
- The Fade & Hold and Breathing patterns.

### Repository

- Reorganized the README around installation, supported agents, and everyday use.
- Moved detailed usage and release instructions into `docs/`.
- Added a feature-request form and simplified contribution, privacy, security, and pull-request guidance.
- Added protected release tags, required native CI checks, and weekly grouped GitHub Actions updates.

Private preview updates use separate `preview-vX.Y.Z-bN` releases. Developer ID and notarized DMG releases follow the release guide.
