<p align="center">
  <img src="Resources/AppIcon.iconset/icon_128x128@2x.png" width="128" height="128" alt="CodexWave app icon">
</p>

<h1 align="center">CodexWave</h1>

<p align="center">
  A native macOS signal studio for the moment your coding agent finishes.
</p>

CodexWave watches supported local coding-agent processes and turns task state into a MacBook keyboard-backlight animation, an optional trackpad haptic, and an optional sound. It lives in the menu bar for quick control and includes a full Signal Studio window for monitoring and tuning the experience.

The runtime has no analytics, account, advertising, or app-authored network client. Processing stays on the Mac. See [Privacy](PRIVACY.md) for the exact local data flow.

> [!IMPORTANT]
> Keyboard control uses the private, unsupported `KeyboardBrightnessClient` API from `CoreBrightness.framework`. CodexWave is intentionally unsandboxed, is not eligible for the Mac App Store, and may stop controlling the backlight after a macOS update. When hardware control is unavailable, the app says so and runs in preview-only mode.

## Highlights

- Watches Codex, Pi, OMP, Claude Code, Antigravity, Grok, Cursor Agent, and OpenCode processes.
- Distinguishes running, completed, failed, approval, skipped, and ended states.
- Includes Breathing, Single Pulse, Triple Pulse, Fade & Hold, and Signature Wave patterns.
- Provides a compact menu-bar controller plus a resizable Signal Studio window.
- Offers optional trackpad haptics, completion sound, quiet mode, Focus awareness, and Smart Light filtering.
- Keeps a short local activity history containing agent or project labels, never prompt or assistant text.
- Supports Open at Login through the macOS `SMAppService` API.
- Offers an optional, reversible Codex notify hook for turn-level events inside a long-running REPL.

## Requirements and support limits

- macOS 13.0 or later.
- A MacBook with a backlit built-in keyboard for physical light effects.
- Swift 5.9 or later and Xcode Command Line Tools when building from source.

The downloadable release is universal when produced by the notarized release workflow. Universal compilation does not guarantee identical hardware behavior: the CoreBrightness route is used on Apple silicon, while the Intel IOKit fallback is best effort and needs model-specific testing. External keyboards and per-key RGB are not supported; MacBook keyboard illumination is a single brightness zone.

## Install a release

1. Open the repository's **Releases** page.
2. Download `CodexWave-<version>-universal.zip` and its matching `.sha256` file.
3. In Terminal, from the download directory, verify the archive:

   ```bash
   shasum -a 256 -c CodexWave-<version>-universal.zip.sha256
   ```

4. Unzip the archive and move `CodexWave.app` to `/Applications`.
5. Open CodexWave. Its keyboard icon appears in the menu bar.

Only the versioned universal ZIP produced after Developer ID signing, Apple notarization, ticket stapling, Gatekeeper assessment, and checksum generation is a distribution artifact. `.build/CodexWave.app` is a local build unless those release steps completed.

Open at Login may require approval in **System Settings → General → Login Items**. Keep the app in `/Applications` so its location remains stable.

## Build locally

```bash
swift test
./build-app.sh
open .build/CodexWave.app
```

The default bundle is native-architecture and ad-hoc signed for local use. Gatekeeper trust on another Mac is not implied.

Other local options:

```bash
./build-app.sh --universal
./build-app.sh --install
```

`--install` validates a staged copy, stops an existing CodexWave process, and replaces only `/Applications/CodexWave.app`. It does not turn an ad-hoc build into a public release.

The Codex desktop Run action uses the project-local entrypoint:

```bash
./script/build_and_run.sh
./script/build_and_run.sh --verify
```

The script also supports `--debug`, `--logs`, and `--telemetry`.

## Codex notify hook

Process-exit detection works without modifying Codex. For turn-level completion, approval, and failure signals inside a long-running Codex session, open **CodexWave Settings → Codex turn hook** and install the optional hook.

The installer updates `~/.codex/config.toml`. If another `notify` command exists, CodexWave asks before replacing it and saves the previous notify assignment as `~/.codex/config.toml.codexwave-backup` with private permissions. Removing the hook from Settings merges that assignment back into the current configuration when available.

The bundled helper is local and metadata-only:

- It accepts only a recognized event type and, when present, the final project-folder name.
- It discards prompt text, assistant text, and absolute working paths before writing anything.
- It writes a unique, mode-`0600` handoff file under `~/Library/Application Support/CodexWave`.
- The app consumes and deletes that file; stale handoff files are removed on launch.
- No hook data is sent over the network.

Before deleting the app, use **Remove Hook** or **Remove and Restore Previous Hook** in Settings. If the app was already removed, inspect `~/.codex/config.toml.codexwave-backup` and manually merge its saved notify assignment into the current configuration rather than overwriting the whole file.

## How process detection works

CodexWave samples the local process table every two seconds on a utility queue. It matches supported standalone executables and common `node`, `bun`, `npx`, `pnpm`, `yarn`, `deno`, or Python wrappers. Processes inside another `.app/Contents` bundle and CodexWave itself are ignored. Commands shorter than the polling interval can be missed; the optional Codex hook closes that gap for supported Codex events.

## Uninstall

1. Remove the Codex hook from Settings, if installed.
2. Turn off Open at Login.
3. Quit CodexWave.
4. Move `/Applications/CodexWave.app` to the Trash.
5. Optionally remove CodexWave's preferences and `~/Library/Application Support/CodexWave` data.

## Create a signed release

Release credentials belong in the login keychain and environment, never in the repository.

```bash
export CODEXWAVE_SIGN_IDENTITY='Developer ID Application: …'
export CODEXWAVE_NOTARY_PROFILE='codexwave-notary'
./build-app.sh --notarize
```

`--notarize` always builds both architectures. It fails if either setting is missing, if the signature is not a Developer ID Application signature, if hardened runtime or secure timestamps are absent, if Apple does not return `Accepted`, or if staple/Gatekeeper validation fails. Only then does it create:

```text
dist/CodexWave-<version>-universal.zip
dist/CodexWave-<version>-universal.zip.sha256
```

Add `--install` to replace the local `/Applications/CodexWave.app` only after all release validations succeed.

## Project policy

- [Contributing](CONTRIBUTING.md)
- [Security policy](SECURITY.md)
- [Privacy](PRIVACY.md)
- [Changelog](CHANGELOG.md)
- [MIT license](LICENSE)

Codex, Claude, Cursor, Grok, OpenCode, and the other product names referenced here belong to their respective owners. CodexWave is an independent project and is not affiliated with or endorsed by those owners.
