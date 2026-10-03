# Updates

CodexWave uses Sparkle to download and install signed updates from GitHub. No GitHub account, token, or command-line tool is required in the app.

## In the app

Choose **Check for Updates…** in the menu, or open **Settings → Updates**. Daily checks are enabled by default while the app is running. You choose when to install and restart.

The feed and release downloads must be publicly accessible. While this repository is private, online checks are unavailable. Making the repository public exposes the existing feed and release URLs; no app configuration change is needed. A failed check is never reported as “up to date.”

Versions 1.4.0 and 1.4.1 used an experimental authenticated channel. Install 1.4.2 or later once to use account-free updates. The app removes its old authentication preference and attempts to delete any token those previews saved in Keychain. It does not change your GitHub CLI sign-in.

## Publishing an update

1. Increment `CFBundleVersion` and update `CFBundleShortVersionString` in `Resources/Info.plist`. Keep the embedded signing key unchanged.
2. Update `docs/update-notes.md` with the changes users should see.
3. Merge into `main` and wait for all three required CI checks on that commit.
4. Run **Publish update** from GitHub Actions on `main`.

The publisher builds the verified commit as a universal app in a fresh detached worktree, signs the archive and feed with Ed25519, publishes a preview release, and advances `appcast.xml` on the `updates` branch. It can prepare releases while the repository is private and continues to work after it becomes public. It never changes repository visibility.

The feed URL is:

```text
https://raw.githubusercontent.com/cankulekci/CodexWave/updates/appcast.xml
```

Archives use ordinary GitHub release download URLs, with the release tag and ZIP filename in the path. Neither request carries credentials. Release tags use `preview-vX.Y.Z-bN` and build numbers must increase.

The feed advances only after the archive is uploaded and its SHA-256 matches GitHub's stored asset. The publisher does not overwrite existing versioned assets. If a run leaves an unpublished draft, inspect it before retrying.

## Signing

The `updates` GitHub environment is restricted to `main` and holds the `SPARKLE_PRIVATE_KEY` signing secret. Only the public key is embedded in the app. Both the feed and archive must pass signature verification before installation; archives are checked before extraction.

The maintainer's local signing key is stored in Keychain under the Sparkle account `com.codexwave.CodexWave.updates`. Preserve this key across releases. It is separate from the removed user authentication token.

To publish locally from a clean, CI-verified main checkout:

```sh
python3 scripts/publish-update.py
```

The publisher does not use the existing `.build/CodexWave.app`. Its temporary worktree is removed after success or failure. Build subprocesses do not receive the publishing token or signing seed.

Maintainer publishing requires GitHub write access. App users do not need it.

These preview ZIPs are not Apple-notarized. The separate [DMG release workflow](releasing.md) requires Developer ID and notarization credentials.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| Updates unavailable | The repository, feed, and release must be public. Also check the network connection. |
| Update cannot be verified | Retry once; if it persists, report the version. Do not bypass signature checks. |
| No newer version | Compare the installed build number with the feed. Checks use build numbers, not just the displayed version. |
| Update needs permission | Allow the normal macOS authorization needed to replace the app. |

See [Privacy](../PRIVACY.md) for network and storage details.
