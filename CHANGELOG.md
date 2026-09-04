# Changelog

All notable changes to CodexWave are documented here. The project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and intends to use [Semantic Versioning](https://semver.org/spec/v2.0.0.html) for public releases.

## [Unreleased]

### Added

- Dedicated macOS Settings scene.
- Project-local build-and-run action for the Codex desktop app.
- Privacy, security, contribution, and release documentation.
- Pi lifecycle integration based on `agent_start` and `agent_settled`, with exact managed-file installation and multi-session state restoration.
- Local `--dmg` packaging checks that create an explicitly unpublishable, ad-hoc-signed universal DMG under `.build`.
- A credential-gated GitHub release workflow that validates exact `vX.Y.Z` tags after GitHub's version-like tag trigger.
- Native Apple-silicon and Intel launch checks, including pre-publication smoke tests of the exact notarized DMG payload on macOS 14 and 15.

### Changed

- Optional Codex hook now sends metadata-only, per-event local payloads with private file permissions and deletes them after consumption.
- Existing Codex notify configuration is backed up before replacement and can be restored when the hook is removed.
- The supported deployment target is macOS 14 or later, matching the oldest runtime-tested release runner.
- Release tags are restricted to the maintainer, made immutable by repository rulesets, anchored to `main`, and revalidated immediately before publication.
- Release packaging now signs nested code and the outermost universal DMG, requires Developer ID credentials, notarizes and staples the DMG, validates its mounted contents and Gatekeeper assessment, and emits only a versioned DMG with a SHA-256 checksum under `dist/`.
- GitHub release assets remain private to authenticated users with repository read access. No signed GitHub release has been published yet; clean-machine testing remains required before making model-specific keyboard-light compatibility claims.
- Local installation now stages and validates an exact replacement before updating `/Applications/CodexWave.app`.
- Menu-bar controls now use standard macOS controls and plain status text.
- Pi's long-lived idle terminal process is no longer reported as active work.
- Bare interactive processes and persistent automation transports for every supported agent are ignored; only explicit one-shot commands use process lifetime as active status.
- Lifecycle activity now requires a live process, its active-state marker, and the same process-birth identity, so missed settle notifications, crashes, and reused PIDs cannot leave an idle or unrelated process marked as running.
- Headless flags found after `--` are treated as prompt text, and Codex subcommands are parsed after known global options to avoid false activity.
- OpenCode v2's `opencode2` executable is recognized without treating its idle TUI as active.
- The menu-bar activity list now keeps a live session row above recent completions.
- Keyboard signals now use deeper contrast and longer transitions.
- Wave is now the default pattern and drives the continuous running animation.
- Recent history retention now matches the three records exposed in the menu.

### Removed

- Signal Studio window, simulated keyboard artwork, decorative status pills, and duplicate controls.
- The redundant 15-minute quiet mode; Pause remains the single temporary stop control.
- Fade & Hold; approval requests now use the Wave signal.
- Breathing pattern.

### Security

- Removed prompt text, assistant text, and absolute working paths from hook persistence and recent history.
- Removed the unnecessary false App Sandbox entitlement.

Release headings should move these entries from `Unreleased` to a versioned, dated section when a GitHub release is actually published. Historical releases have not been reconstructed from unavailable tag history.
