# Releasing CodexWave

This guide covers maintainer packaging. For a local install, use the [README](../README.md#install).

The app has a separate [update channel](updates.md) using Ed25519-signed preview archives. The Developer ID and notarized DMG workflow described here still requires its signing credentials.

## Local builds

```sh
./build-app.sh --install
./build-app.sh --universal --install
./build-app.sh --dmg
```

The first command builds for the current architecture. The second builds both Apple silicon and Intel. The third checks universal disk-image packaging and writes:

```text
.build/CodexWave-<version>-local-unnotarized.dmg
```

Without a signing identity, these builds are ad-hoc signed. Supplying an identity without `--notarize` still produces a non-notarized build. The update publisher can package a verified universal app as a signed preview; local test DMGs remain outside the official release path.

## Signed packaging

Use a **Developer ID Application** certificate and a validated `notarytool` keychain profile:

```sh
export CODEXWAVE_SIGN_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export CODEXWAVE_NOTARY_PROFILE='codexwave-notary'
./build-app.sh --notarize
```

The script builds universal app and helper binaries, signs the nested code and DMG, submits the DMG for notarization, and staples the accepted ticket. It verifies signatures, architectures, deployment targets, mounted contents, and Gatekeeper assessment before writing:

```text
dist/CodexWave-<version>-universal.dmg
dist/CodexWave-<version>-universal.dmg.sha256
```

Certificates, private keys, passwords, and generated archives belong outside Git.

## GitHub setup

The [`release.yml`](../.github/workflows/release.yml) workflow uses the `release-signing` environment with these secrets:

| Secret | Value |
| --- | --- |
| `MACOS_CERTIFICATE_P12_BASE64` | Base64-encoded Developer ID certificate and private key export |
| `MACOS_CERTIFICATE_PASSWORD` | Password for the certificate export |
| `APPLE_API_KEY_P8_BASE64` | Base64-encoded App Store Connect API private key |
| `APPLE_API_KEY_ID` | API key ID |
| `APPLE_API_ISSUER_ID` | API issuer ID |

The workflow imports signing material into a temporary keychain. Configure these secrets through GitHub's environment settings; never commit their values.

## Release steps

GitHub retired its macOS 14 runner. The existing required check named `macOS 14 · Apple Silicon` passes only when the supported macOS build and test matrix succeeds. Once the `main` rule requires `macOS 26 · Apple Silicon` instead, remove the old check job. The minimum deployment target is macOS 14. Test that version on a Mac where it is installed.

1. Merge the intended changes into `main` after all required CI checks pass.
2. Set `CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist`. Update `CHANGELOG.md` and the user-facing notes in `docs/update-notes.md`, then merge the preparation change.
3. Test the release candidate on the Mac models and macOS versions you intend to list as supported.
4. Create and push a tag in the exact form `vX.Y.Z`, matching `CFBundleShortVersionString`, on the prepared `main` commit.
5. Wait for the release workflow to finish and verify the resulting release assets.

Release tags are restricted to the maintainer and cannot be moved or deleted. The workflow checks that the tag points to a commit reachable from `main`, then rechecks the remote tag before publication.

Before publishing, it installs the exact notarized DMG payload in Applications and runs helper and launch checks on macOS 26 Apple silicon, macOS 15 Apple silicon, and macOS 15 Intel. Keyboard and haptic behavior require physical hardware tests.

## Verify a release

Download the DMG and matching `.sha256` file from the same release. Keep them in one folder and substitute the actual version for `X.Y.Z`:

```sh
shasum -a 256 -c CodexWave-X.Y.Z-universal.dmg.sha256
codesign --verify --strict --verbose=2 CodexWave-X.Y.Z-universal.dmg
xcrun stapler validate CodexWave-X.Y.Z-universal.dmg
spctl --assess --type open --context context:primary-signature --verbose=2 CodexWave-X.Y.Z-universal.dmg
```

Open the DMG, drag CodexWave to Applications, and verify the installed app:

```sh
codesign --verify --deep --strict --all-architectures --verbose=2 /Applications/CodexWave.app
spctl --assess --type execute --verbose=2 /Applications/CodexWave.app
```

Test the downloaded release on a clean machine with normal quarantine handling before documenting hardware compatibility.
