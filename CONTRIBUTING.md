# Contributing

Bug reports, hardware testing, documentation fixes, and pull requests are welcome. For a larger change, open an issue first to discuss the behavior and scope.

## Development

Use macOS 14 or later, Swift 5.9 or later, and Xcode Command Line Tools. From a local clone:

```sh
swift test --jobs 2
./build-app.sh --install
open /Applications/CodexWave.app
```

`--install` replaces `/Applications/CodexWave.app` after validating the new bundle. To keep a development build in `.build` and launch it there instead:

```sh
./script/build_and_run.sh --verify
```

The run script stops any running CodexWave instance before launching the development build. Local builds use an ad-hoc signature; contributors do not need a signing certificate.

## Source layout

| Path | Contents |
| --- | --- |
| `Sources/CodexWave` | Menu bar, Settings, app state, and feedback services |
| `Sources/CodexWaveCore` | Agent matching, session tracking, integrations, and signal policies |
| `Sources/CodexWaveBridge` | Objective-C access to process metadata and keyboard brightness |
| `Sources/CodexWaveHook` | Event helper and terminal command wrapper |
| `Tests/CodexWaveCoreTests` | Unit tests |
| `Resources` | App icon, bundle metadata, and entitlements |

## Checks

For code changes, run:

```sh
bash -n build-app.sh script/build_and_run.sh
plutil -lint Resources/Info.plist Resources/CodexWave.entitlements
swift test --jobs 2
python3 scripts/verify-command-helper.py .build/debug/codexwave-hook
python3 scripts/test-update-publishing.py
./build-app.sh
```

The build script checks the app and helper signatures. CI also launches native builds on macOS 14 and 15 with Apple silicon, and macOS 15 with Intel. Packaging changes should pass `./build-app.sh --dmg`; see [Releasing](docs/releasing.md).

For documentation changes, check the links, commands, and any feature claims against the current source.

### Integration and hardware checks

After installing the app, `python3 scripts/verify-live-app.py` checks command results, completion grouping, Claude event handling, and session restoration. It restarts the installed app and adds fixture records to its three-entry history. Monitoring and the Command and Claude agents must be enabled.

That script uses a local Claude event fixture. Test with a real agent session before claiming an integration works with a particular agent version. For keyboard, haptic, or notification changes, describe what you observed and include your Mac model and macOS version.

## Pull requests

Use a branch and open a pull request into `main`. Explain the problem, the resulting behavior, and how you checked it. Add screenshots for interface changes when useful. Required CI checks must pass and review conversations must be resolved before merging.

When changing the app:

- Keep process matching and signal policies testable in `CodexWaveCore`.
- Preserve unrelated agent settings when installing or removing integrations.
- Keep prompts, responses, raw command lines, and full working paths out of stored activity data.
- Treat idle terminals as idle; use lifecycle events for interactive activity.
- Keep menu actions compact and use standard macOS controls.

GitHub Actions are pinned to commit hashes. Dependabot proposes grouped updates weekly; those updates follow the same checks as other pull requests.

See [Privacy](PRIVACY.md) for data handling, [Security](SECURITY.md) for vulnerability reports, and [Releasing](docs/releasing.md) for signing and distribution.

Sparkle is pinned in `Package.swift` and `Package.resolved`. The build script embeds its framework and signs nested helpers before signing the app. Keep the tools version and checksum in `scripts/fetch-sparkle-tools.py` aligned when updating Sparkle. See [Updates](docs/updates.md) for publication requirements and repository visibility limits.
