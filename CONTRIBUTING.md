# Contributing

Thanks for improving CodexWave. Small, focused pull requests with reproducible evidence are easiest to review.

## Development setup

You need macOS 13 or later, Swift 5.9 or later, and Xcode Command Line Tools.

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
```

A pull request should explain the user-visible result, list the validation performed, and call out anything that could not be verified on the contributor's hardware.

## Product guardrails

- Keep runtime behavior local unless a separate proposal clearly explains the data flow and obtains project approval.
- Never persist prompt text, assistant text, absolute working paths, or raw agent command lines.
- Keep the hook removable and preserve an existing Codex notify configuration before replacement.
- Treat private CoreBrightness behavior as unsupported and fall back honestly when hardware access is unavailable.
- Do not claim hardware compatibility from compilation alone; name the Mac model and macOS version used for a hardware test.
- Keep signing certificates, private keys, notary profiles, and generated release archives out of Git.
- Do not weaken hardened runtime or add entitlements without a concrete, documented need.
- Keep menu-bar actions compact and preserve keyboard and standard macOS window behavior in Signal Studio and Settings.

## Signing and releases

Contributors do not need a Developer ID identity. Local builds are ad-hoc signed. Maintainers create public binaries with `./build-app.sh --notarize`; release credentials remain in the maintainer's keychain and environment.

Do not upload or publish a locally signed `.build/CodexWave.app` as an official release.

## Issues and security

Use a normal GitHub issue for reproducible bugs and feature proposals. Use the private process in [SECURITY.md](SECURITY.md) for vulnerabilities or accidental exposure of user data.
