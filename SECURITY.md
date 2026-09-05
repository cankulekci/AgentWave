# Security policy

## Supported versions

Security fixes target the latest published CodexWave release and the current `main` branch. Older builds may receive a fix when practical, but there is no guaranteed support window.

## Report a vulnerability

This repository is private. Report vulnerabilities in a repository issue, which is visible to people with repository access. If a report needs a narrower audience, first ask the maintainer for a private channel without including the sensitive details. Never attach credentials, signing keys, keychain exports, or raw user data, even to a private issue. If the repository later becomes public, use GitHub's private vulnerability reporting when available instead of posting vulnerability details publicly.

Include only what is needed to reproduce and assess the problem:

- affected CodexWave version and macOS version;
- hardware architecture;
- the observed and expected behavior;
- minimal reproduction steps; and
- relevant logs with personal paths, project names, and credentials removed.

Reports are handled on a best-effort basis. No response or remediation deadline is promised.

## Security boundaries

CodexWave is a local, unsandboxed menu-bar app because keyboard control depends on a private macOS framework. That choice is disclosed and is not equivalent to a sandboxed Mac App Store security model.

The app reads local process metadata to recognize supported agents, can change built-in keyboard brightness, can query Focus and ambient-light state, can manage the exact `~/.pi/agent/extensions/codexwave.ts` file when the user installs the Pi integration, and can update `~/.codex/config.toml` when the user installs the optional Codex hook. It does not require administrator privileges and should never ask for a signing certificate, notary credential, API key, or account password.

The local integrations accept only recognized event metadata and write private handoff files. The Pi installer refuses to replace or remove an unrelated file at its managed path. The Codex hook keeps a private backup before replacing an existing notify configuration. A vulnerability that leaks prompt or assistant content, persists raw command lines, overwrites an unmanaged integration, bypasses hook confirmation, or allows an untrusted path to escape the application-support directory is in scope.

## Verifying a downloaded release

Download the DMG and matching `.sha256` file from the same GitHub release, then run:

```bash
shasum -a 256 -c CodexWave-X.Y.Z-universal.dmg.sha256
```

Inspect the outermost release container before opening it:

```bash
codesign --verify --strict --verbose=2 CodexWave-X.Y.Z-universal.dmg
xcrun stapler validate CodexWave-X.Y.Z-universal.dmg
spctl --assess --type open --context context:primary-signature --verbose=2 CodexWave-X.Y.Z-universal.dmg
```

After dragging the app to Applications, its nested signatures can be checked with:

```bash
codesign --verify --deep --strict --all-architectures --verbose=2 /Applications/CodexWave.app
spctl --assess --type execute --verbose=2 /Applications/CodexWave.app
```

A source build or local packaging-test DMG with an ad-hoc signature is valid only for local development and is not an official distributable release.
