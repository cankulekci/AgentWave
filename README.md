# CodexWave

CodexWave is a macOS menu-bar utility that watches supported local coding agents. It can signal process and turn events with the built-in MacBook keyboard backlight, an optional trackpad haptic, and an optional sound.

It supports Codex, Pi, OMP, Claude Code, Antigravity, Grok, Cursor Agent, and OpenCode. Monitoring can be paused and individual agents can be disabled. The continuous running animation and ambient-light filter are optional and off by default.

## Requirements and limits

- macOS 14 or later.
- Swift 5.9 or later and Xcode Command Line Tools for source builds.
- A MacBook with a backlit built-in keyboard for physical light effects.

Release builds contain native Apple-silicon and Intel executables and declare macOS 14 as their minimum system version. Keyboard control uses the private, unsupported `KeyboardBrightnessClient` API from `CoreBrightness.framework`. CodexWave is unsandboxed, cannot be distributed through the Mac App Store, and may stop controlling the keyboard after a macOS update. Apple-silicon hardware uses CoreBrightness; the Intel fallback is best effort. External keyboards and per-key lighting are not supported. A universal binary establishes CPU compatibility, not keyboard-light compatibility; release candidates still need clean-machine testing on the Mac models and macOS versions being claimed.

## Accurate activity detection

CodexWave never treats a bare interactive agent terminal or background service as active work because those processes can remain open indefinitely while idle. Process monitoring is limited to explicit one-shot runs such as `codex exec`, `claude -p` or `claude ultrareview`, `omp -p` or `omp commit`, `agy -p`, `grok -p`, `cursor-agent -p`, and `opencode run` or `opencode2 run`. Persistent automation transports—including Claude streaming input/daemons/attachments, OMP RPC/ACP, Antigravity streaming input/microphone/remote-control services, Grok agent servers/dashboards/wrapped processes, Cursor ACP/private workers, and interactive or wizard OpenCode runs—are ignored while they wait between turns. Pi uses lifecycle events for accurate interactive status. The optional Codex hook reports interactive turn completion even when its TUI remains open.

## Build and install

```bash
swift test --jobs 2
./build-app.sh --install
```

The default build targets the current architecture and is ad-hoc signed for local use. To build both Apple-silicon and Intel executables:

```bash
./build-app.sh --universal --install
```

To test the disk-image layout locally:

```bash
./build-app.sh --dmg
```

This writes `.build/CodexWave-<version>-local-unnotarized.dmg`. It is ad-hoc signed, is only for packaging checks, and must not be uploaded as a release.

The project-local Codex run action uses:

```bash
./script/build_and_run.sh --verify
```

## Accurate Pi activity

Pi keeps its terminal process open while waiting for the next prompt, so process presence is not treated as active work. Install the local integration from **Settings → Agents → Pi activity integration**. It uses Pi's `agent_start` and `agent_settled` lifecycle events, so Pi appears as running only during real agent work. Run `/reload` once in Pi sessions that were already open when the integration was installed or updated.

The installer manages only `~/.pi/agent/extensions/codexwave.ts`. If an unrelated file already exists at that path, CodexWave leaves it unchanged.

## Optional Codex hook

Process monitoring works without changing Codex. The optional legacy notify hook reports interactive turn completion while a Codex process stays open; the current Codex notify interface does not report approval or failure outcomes. Install or remove it from **Settings → Agents → Codex turn hook**.

The installer updates `~/.codex/config.toml`. If another root-level `notify` command exists, CodexWave asks before replacing it and stores only that previous assignment in `~/.codex/config.toml.codexwave-backup`. Removing the hook merges the saved assignment back without replacing the rest of the configuration.

The bundled helper accepts a recognized event type and, when available, a process ID and the final project-folder name. It discards prompt text, assistant text, and absolute paths. Handoff files use mode `0600` under `~/Library/Application Support/CodexWave` and are deleted after the app reads them. While a Pi turn is active, one metadata-only state file remains there so an app restart can restore the correct status; restoration requires the same PID and process-birth identity, and the file is removed when Pi settles.

## Installing a release

No GitHub release is published yet. When a release is available, users with read access to this private repository can install it as follows:

1. Download `CodexWave-X.Y.Z-universal.dmg` and `CodexWave-X.Y.Z-universal.dmg.sha256` from the matching GitHub release.
2. Keep both files in the same folder and verify the download:

   ```bash
   shasum -a 256 -c CodexWave-X.Y.Z-universal.dmg.sha256
   ```

3. Open the DMG and drag `CodexWave.app` to the `Applications` shortcut.
4. Launch CodexWave from Applications.

The repository remains private, so GitHub requires an authenticated account with repository read access before it will show or download release assets.

## Distribution

A distributable binary must be signed with a Developer ID Application certificate and notarized by Apple. Local ad-hoc builds and DMGs are not release artifacts.

```bash
export CODEXWAVE_SIGN_IDENTITY='Developer ID Application: …'
export CODEXWAVE_NOTARY_PROFILE='codexwave-notary'
./build-app.sh --notarize
```

The notarization path builds a universal app, signs the helper and app with Developer ID, creates and signs the outermost DMG, submits that DMG to Apple, staples the accepted ticket, and runs integrity, signature, architecture, minimum-system-version, mounted-content, and Gatekeeper checks. Only after those checks pass does it write `dist/CodexWave-<version>-universal.dmg` and its `.sha256` file. Before publication, the GitHub workflow installs that exact payload into `/Applications`, exercises the bundled helper, and launches the app on macOS 14 Apple silicon plus macOS 15 Apple silicon and Intel. It does not emit a release ZIP.

GitHub's version-like tag trigger is followed by an exact `vX.Y.Z` validation whose version must match `CFBundleShortVersionString`. The tagged commit must be reachable from `main`, and protected release tags cannot be moved or deleted. The signed release workflow also requires the maintainer credentials documented in [CONTRIBUTING.md](CONTRIBUTING.md). Creating the workflow and packaging path does not by itself mean a release has been published.

## Local data and removal

CodexWave has no account, analytics SDK, advertising SDK, crash-reporting SDK, or app-authored network client. It stores preferences and the three recent event records shown in the menu, containing a timestamp, source, result, and short agent or project label. See [PRIVACY.md](PRIVACY.md) for the complete data flow.

Before deleting the app, remove the Pi integration and optional Codex hook from Settings, then turn off Open at Login. Quit CodexWave and move `/Applications/CodexWave.app` to the Trash.

Development notes are in [CONTRIBUTING.md](CONTRIBUTING.md). Security reports follow [SECURITY.md](SECURITY.md). The source is available under the [MIT License](LICENSE).
