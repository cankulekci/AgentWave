# Contributing

Thanks for improving CodexWave. Small, focused pull requests with reproducible evidence are easiest to review.

## Development setup

You need macOS 14 or later, Swift 5.9 or later, and Xcode Command Line Tools.

```bash
cd codexwave
swift test
./script/build_and_run.sh --verify
```

Run those commands from a local clone or fork. The run script stops an existing CodexWave process, builds a real `.app` bundle, launches it, and confirms that its process is alive.

## Project layout

- `Sources/CodexWave`: app state, services, and SwiftUI scenes.
- `Sources/CodexWaveCore`: testable matching, hook, policy, and signal logic.
- `Sources/CodexWaveBridge`: narrow Objective-C bridges for process and keyboard access.
- `Sources/CodexWaveHook`: the metadata-only Codex notify helper.
- `Tests/CodexWaveCoreTests`: unit tests.
- `Resources`: bundle metadata, entitlements, and app icon.

## Before opening a pull request

Run the same checks used by CI:

```bash
bash -n build-app.sh script/build_and_run.sh
plutil -lint Resources/Info.plist Resources/CodexWave.entitlements
swift test --jobs 2
swift build --configuration release --jobs 2
./build-app.sh
codesign --verify --strict --all-architectures --verbose=2 .build/CodexWave.app/Contents/MacOS/codexwave-hook
codesign --verify --strict --all-architectures --verbose=2 .build/CodexWave.app
./build-app.sh --dmg
```

`./build-app.sh --dmg` creates `.build/CodexWave-<version>-local-unnotarized.dmg` and validates the universal disk-image layout. That artifact remains ad-hoc signed and must not be published. A pull request should explain the user-visible result, list the validation performed, and call out anything that could not be verified on the contributor's hardware.

## Repository maintenance

Work on a branch and open a pull request into `main`. The protected branch requires the three native CI checks (macOS 14 Apple silicon, macOS 15 Apple silicon, and macOS 15 Intel) to pass against the latest base. Force-pushing or deleting `main` is blocked. A second reviewer is not mandatory for this single-maintainer repository, but review conversations must be resolved before merging.

Dependabot checks pinned GitHub Actions once a week and groups proposed updates into one pull request. Updates still require passing CI and a maintainer merge; they are not merged automatically. Keep action references pinned to full commit hashes.

## Product guardrails

- Keep runtime behavior local unless a separate proposal clearly explains the data flow and obtains project approval.
- Never persist prompt text, assistant text, absolute working paths, or raw agent command lines.
- Keep the hook removable and preserve an existing Codex notify configuration before replacement.
- Treat long-lived interactive agents as active only when a supported lifecycle signal proves work is in progress.
- Treat private CoreBrightness behavior as unsupported and fall back honestly when hardware access is unavailable.
- Do not claim hardware compatibility from compilation alone; name the Mac model and macOS version used for a hardware test.
- Keep signing certificates, private keys, notary profiles, and generated release archives out of Git.
- Do not weaken hardened runtime or add entitlements without a concrete, documented need.
- Keep menu-bar actions compact and use standard macOS controls in the menu and Settings.

## Signing and releases

Contributors do not need a Developer ID identity. Without `CODEXWAVE_SIGN_IDENTITY`, local builds and `./build-app.sh --dmg` are ad-hoc signed and are not distributable release artifacts. Supplying an identity without `--notarize` still produces a local-only, non-notarized build.

Maintainers create a distributable artifact with `./build-app.sh --notarize`. That path requires a Developer ID Application identity and a validated `notarytool` keychain profile. It produces only these release assets:

- `dist/CodexWave-<version>-universal.dmg`
- `dist/CodexWave-<version>-universal.dmg.sha256`

The DMG contains native Apple-silicon and Intel executables and declares macOS 14 or later. That does not prove keyboard-light control on every MacBook: the feature depends on the model, macOS behavior, and the private CoreBrightness interface. Test the downloaded, quarantined release on clean machines before making a hardware-compatibility claim.

Ordinary CI launches native builds on `macos-14` and `macos-15` Apple-silicon runners plus the `macos-15-intel` runner. The release workflow goes further by installing the exact notarized DMG payload in `/Applications`, exercising its helper, applying quarantine metadata for Gatekeeper assessment, and launching it on all three runners before publication. These are software launch checks, not physical MacBook keyboard-light tests.

GitHub watches version-like tags, then the release workflow rejects anything outside the exact `vX.Y.Z` form or with a version that differs from `CFBundleShortVersionString` in `Resources/Info.plist`. Release tags must come from `main`; active GitHub rulesets restrict creation to the maintainer and prevent updates or deletion. The `release-signing` GitHub environment requires these five secrets:

- `MACOS_CERTIFICATE_P12_BASE64`
- `MACOS_CERTIFICATE_PASSWORD`
- `APPLE_API_KEY_P8_BASE64`
- `APPLE_API_KEY_ID`
- `APPLE_API_ISSUER_ID`

The workflow imports the signing material into a temporary keychain, builds and notarizes the DMG, verifies the final asset and checksum, and then creates the GitHub release. The remote tag is dereferenced and compared with the built commit again immediately before publication. No release exists until that tag workflow completes successfully. Because the repository is private, only authenticated users with repository read access can view or download its releases.

Do not upload or publish a locally signed `.build/CodexWave.app` or `*-local-unnotarized.dmg` as an official release. Keep certificates, API keys, passwords, notary profiles, and decoded signing material out of commits and release assets.

## Issues and security

Use a normal GitHub issue for reproducible bugs and feature proposals. Use the private process in [SECURITY.md](SECURITY.md) for vulnerabilities or accidental exposure of user data.
