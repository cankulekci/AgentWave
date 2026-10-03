# Changelog

As of 7 September 2026, the latest GitHub preview is 1.4.1 (build 15). The 1.4.2 through 1.4.8 entries describe local development changes that are not yet merged into `main` or available as GitHub downloads.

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
