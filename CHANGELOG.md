# Changelog

All notable changes to CodexWave are documented here. The project follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and intends to use [Semantic Versioning](https://semver.org/spec/v2.0.0.html) for public releases.

## [Unreleased]

### Added

- Resizable Signal Studio window and dedicated macOS Settings scene.
- Project-local build-and-run action for the Codex desktop app.
- Read-only GitHub Actions checks on macOS 15, including native and universal bundle assembly.
- Privacy, security, contribution, and release documentation.

### Changed

- Optional Codex hook now sends metadata-only, per-event local payloads with private file permissions and deletes them after consumption.
- Existing Codex notify configuration is backed up before replacement and can be restored when the hook is removed.
- Release packaging now signs nested code inside-out, requires Developer ID credentials for notarization, validates Apple's accepted ticket and Gatekeeper assessment, and emits a versioned universal ZIP with a SHA-256 checksum.
- Local installation now stages and validates an exact replacement before updating `/Applications/CodexWave.app`.

### Security

- Removed prompt text, assistant text, and absolute working paths from hook persistence and recent history.
- Removed the unnecessary false App Sandbox entitlement.

Release headings should move these entries from `Unreleased` to a versioned, dated section when a GitHub release is actually published. Historical releases have not been reconstructed from unavailable tag history.
