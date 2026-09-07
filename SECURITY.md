# Security

This page describes **1.4.1**, the version currently on `main`. For the unreleased 1.4.3 changes, see [Version status](README.md#version-status).

## Reporting a vulnerability

The repository is currently private. Open a repository issue with a brief description; it is visible to people with repository access. If the details need a smaller audience, ask the maintainer for a separate channel before sharing them.

Include the affected version or commit, macOS version, and minimal reproduction steps. Remove credentials, private project data, and personal paths from logs or examples.

Fixes are made on `main` and included in the next release. There is no guaranteed response time or support window for older builds.

## Scope

CodexWave is a local app that runs without App Sandbox. It reads process metadata and uses a private macOS framework for keyboard brightness. It also handles local agent events and, when requested, changes the integration files listed in [Privacy](PRIVACY.md).

Issues worth reporting include:

- Prompt, response, or command content being stored or exposed.
- Event files being written outside the application-support directory.
- An integration overwriting unrelated settings or files.
- Replacement of an existing Codex notify command without confirmation.
- Untrusted input causing unintended command execution.
- GitHub update credentials being sent outside their intended repository endpoints.
- An unsigned or modified update feed or archive being accepted.

Unavailable keyboard control on a particular Mac or macOS version is usually a compatibility bug and can use the regular bug-report form.

## Release verification

When a packaged release is available, download its DMG and matching checksum file from the same [GitHub release](https://github.com/cankulekci/CodexWave/releases):

```sh
shasum -a 256 -c CodexWave-X.Y.Z-universal.dmg.sha256
```

Official DMG release packaging requires a Developer ID signature and Apple notarization. The current private preview channel instead authenticates its update feed and ZIP archives with the Ed25519 key embedded in the app. It does not claim Apple notarization. See [Updates](docs/updates.md) for that channel and [Releasing](docs/releasing.md#verify-a-release) for DMG signature and Gatekeeper checks.
