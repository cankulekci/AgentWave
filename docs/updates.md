# Updates

This page describes **1.4.1**, the version currently on `main`. For the unreleased 1.4.3 changes, see [Version status](../README.md#version-status).

CodexWave uses Sparkle to check, download, verify, and install updates from this private GitHub repository. The feed and every update archive are signed with Ed25519. The current channel distributes private previews; they are not Apple-notarized DMG releases.

The unreleased 1.4.3 build removes these sign-in options and uses public download URLs. It cannot check for updates while this repository is private. The workflow and commands below belong to the 1.4.1 source on `main`.

## In the app

Choose **Check for Updates…** in the menu, or open **Settings → Updates**. Daily checks are enabled by default while the app is running. Turn them off there if you prefer manual checks. You choose when to install and restart.

Access to `cankulekci/CodexWave` is required. There are two sign-in options:

- **GitHub CLI:** uses your existing `gh auth login` sign-in. CodexWave looks for GitHub CLI in the standard Homebrew locations and `/usr/bin`.
- **Saved token:** use a fine-grained GitHub token with **Contents: Read-only** access to this repository. Paste it in Updates settings and choose Save Token. It stays in this Mac's Keychain and can be removed there.

A failed access check is shown as an error, not as “up to date.” Existing versions without the updater need one source installation using `./build-app.sh --install` before they can receive updates.

## Publishing the next update

1. Increment `CFBundleVersion` and update `CFBundleShortVersionString` in `Resources/Info.plist`. Keep the embedded signing key unchanged.
2. Update `docs/update-notes.md` with the changes users should see.
3. Merge into `main` and wait for all three required CI checks on that commit.
4. Run **Publish private update** from GitHub Actions on `main`.

The workflow tests and builds a universal app, signs its archive, publishes a private prerelease, and advances the signed feed on the `updates` branch. Releases use `preview-vX.Y.Z-bN` tags and versioned ZIP filenames. The publisher refuses non-private repositories, unverified source commits, mismatched signing keys, and build numbers that do not advance the channel.

The feed is advanced only after the archive is uploaded and its SHA-256 digest matches GitHub's stored asset. A failed upload leaves the existing feed intact. If a run stops after creating a draft release, inspect that draft before retrying; the publisher does not overwrite existing versioned assets.

## Signing setup

The `private-updates` GitHub environment contains the `SPARKLE_PRIVATE_KEY` secret and is restricted to `main`. The public key is embedded as `SUPublicEDKey` in the app. Feeds must remain signed, and archive signatures are checked before extraction.

The maintainer's local key is stored in Keychain under the Sparkle account `com.codexwave.CodexWave.updates`. Keep that key backed up securely. Losing it can prevent updates to existing preview installations; do not regenerate it as a routine release step.

For an authenticated local publication from a clean, CI-verified main checkout:

```sh
./build-app.sh --universal
python3 scripts/publish-private-update.py
```

This uses the local Keychain key. The workflow supplies the same signing seed through its protected secret. The publisher never writes that secret into the app, repository, feed, or release.

The feed URL is:

```text
https://raw.githubusercontent.com/cankulekci/CodexWave/updates/appcast.xml
```

The app authenticates this raw-file request with an authorization header. Sparkle sets its own feed media type, so the feed uses GitHub's raw-file host rather than the Contents API. Archive downloads use the release-asset API and its binary media type. Tokens are not placed in URLs.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| GitHub access error | Confirm the selected account can read this private repository. Renew an expired token or sign in with GitHub CLI. |
| GitHub CLI not found | Install it in a standard Homebrew location, or use Saved token. |
| Update cannot be verified | Retry once; if it persists, report the version. Do not bypass signature checks. |
| No newer version | Compare the installed build number with the latest private preview. Checks use build numbers, not just the displayed version. |
| Update needs permission | Let Sparkle request the normal macOS authorization needed to replace the app. |

For network behavior and token removal, see [Privacy](../PRIVACY.md). For future Developer ID and notarized DMG distribution, see [Releasing](releasing.md).
