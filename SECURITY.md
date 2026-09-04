# Security policy

## Supported versions

Security fixes target the latest published CodexWave release and the current `main` branch. Older builds may receive a fix when practical, but there is no guaranteed support window.

## Report a vulnerability

If the repository exposes GitHub's **Report a vulnerability** button, use it to open a private security advisory. If private reporting is unavailable, open a public issue asking the maintainers to provide a private channel, without including vulnerability details. Do not put an unpatched exploit, private path, signing identity, certificate, keychain profile, or user data in a public issue.

Include only what is needed to reproduce and assess the problem:

- affected CodexWave version and macOS version;
- hardware architecture;
- the observed and expected behavior;
- minimal reproduction steps; and
- relevant logs with personal paths, project names, and credentials removed.

Reports are handled on a best-effort basis. No response or remediation deadline is promised.

## Security boundaries

CodexWave is a local, unsandboxed menu-bar app because keyboard control depends on a private macOS framework. That choice is disclosed and is not equivalent to a sandboxed Mac App Store security model.

The app reads local process metadata to recognize supported agents, can change built-in keyboard brightness, can query Focus and ambient-light state, and can update `~/.codex/config.toml` when the user explicitly installs the optional hook. It does not require administrator privileges and should never ask for a signing certificate, notary credential, API key, or account password.

The optional hook accepts only recognized event metadata, writes private short-lived handoff files, and keeps a private backup before replacing an existing Codex notify configuration. A vulnerability that leaks prompt or assistant content, persists raw command lines, bypasses hook confirmation, or allows an untrusted path to escape the application-support directory is in scope.

## Verifying a downloaded release

Download the ZIP and matching `.sha256` file from the same GitHub release, then run:

```bash
shasum -a 256 -c CodexWave-<version>-universal.zip.sha256
```

After extracting the app, macOS users can also inspect it with:

```bash
codesign --verify --strict --all-architectures --verbose=2 CodexWave.app
spctl --assess --type execute --verbose=2 CodexWave.app
xcrun stapler validate CodexWave.app
```

A source build with an ad-hoc signature is valid for local development but is not an official distributable release.
