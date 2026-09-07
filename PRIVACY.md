# Privacy

This page describes **1.4.1**, the version currently on `main`. For the unreleased 1.4.3 changes, see [Version status](README.md#version-status).

CodexWave monitors activity locally, without advertising, analytics, or a crash-reporting service. Software updates contact GitHub as described below.

## What the app reads

Process matching reads local process IDs, executable paths, command arguments, and parent process IDs. These are used in memory to recognize agents and group launchers with their children. When available, the app also reads the final working-folder name and identifies the owning application for foreground sound suppression.

Optional features read the ambient-light sensor and Focus state. Keyboard effects read and change the built-in keyboard's brightness. Open at Login uses macOS login-item management.

## What stays on your Mac

| Location | Contents |
| --- | --- |
| macOS preferences for `com.codexwave.CodexWave` | Settings, signal profiles, and up to three recent signal records |
| `~/Library/Application Support/CodexWave` | Temporary event files, active-session state, and a helper lock file |
| macOS Notification Center | Delivered notifications, when enabled |
| macOS Keychain | An optional GitHub update token, if you save one in Updates settings |

A recent signal record contains its time, source, result, short agent or project label, and delivery explanation. Active-session metadata can include the agent, process ID and birth identity, event and turn-start times, owning application identifier, and a project-folder name limited to 80 characters.

CodexWave does not store prompts, assistant responses, tool input or output, raw command lines, full working-directory paths, transcripts, or Claude session identifiers.

Event and session files use private file permissions (`0600`). Events are deleted after the app reads them; unconsumed events older than five minutes are discarded. Active-session files support restoration after relaunch and are removed when the session settles or its original process is gone. Project-folder names may still identify your work, even without a full path.

## Optional integrations

Pi, Claude, and Codex integrations can be installed and removed in Settings. The command helper is installed there and removed by deleting its link.

| Integration | Files changed | Behavior |
| --- | --- | --- |
| Pi | `~/.pi/agent/extensions/codexwave.ts` | Installs the managed extension; refuses to overwrite or remove an unrelated file |
| Claude Code | `~/.claude/settings.json` | Adds or removes CodexWave's exact hook commands while preserving other hooks and settings |
| Codex | `~/.codex/config.toml` | Sets the optional notify hook; asks before replacing an existing notify command |
| Command helper | `~/.local/bin/codexwave` | Creates a link to the bundled helper; refuses to overwrite an unrelated file |

If an existing Codex notify command is replaced, its previous assignment is saved with private permissions in `~/.codex/config.toml.codexwave-backup`. Removing the hook restores that assignment. Other Codex settings are not replaced.

The event helper receives agent events, discards their content, and saves only the metadata described above. The command helper runs the command you supply with inherited terminal input, output, and environment; it does not save the command text or output. CodexWave does not transmit integration data.

## Notifications

macOS notifications are optional and require permission. They can show the agent, project-folder name, and result. Respect Focus suppresses notification requests while Focus is on.

macOS may retain delivered notifications after CodexWave's history is cleared. Dismiss those separately in Notification Center.

## Remove the app and its data

1. Remove the Pi and Claude integrations and the Codex hook in **Settings → Agents**. Reload Pi or restart Claude so existing sessions pick up the change.
2. Turn off **Open CodexWave at login** in General settings.
3. If installed, remove the `~/.local/bin/codexwave` link.
4. Quit CodexWave and move `/Applications/CodexWave.app` to the Trash.

You can clear recent signals with **General → Clear Signal History**. To delete all CodexWave preferences after quitting:

```sh
defaults delete com.codexwave.CodexWave
```

Move the remaining `CodexWave` folder in `~/Library/Application Support` to the Trash in Finder. A missing preferences domain or support folder means there is nothing to remove there.

## Software updates

The private update channel contacts GitHub to check repository access, read the update feed, and download a selected release. Daily checks are enabled by default and can be turned off in **Settings → Updates**. Installation requires your choice to install and restart.

The app uses your existing GitHub CLI sign-in or an optional repository token stored in this Mac's Keychain. CLI credentials remain in memory during the check and are not copied to preferences or files. Saved tokens can be removed in Updates settings. Removing the app or its preferences does not automatically remove a saved Keychain token.

GitHub receives normal connection information, including your IP address and authenticated GitHub identity. CodexWave does not send agent activity, project names, prompts, or a Sparkle system profile. Update preferences, the last check time, and a short status message stay in local preferences. Sparkle temporarily caches downloaded updates under the user's Library/Caches directory.

Feeds and archives are verified against the public signing key embedded in the app. A failed signature stops the update. GitHub's release downloads may redirect to its asset storage; authentication is supplied to the repository’s feed on raw.githubusercontent.com and its GitHub API endpoints, and redirects use the operating system's HTTP handling.

## Development tools

The separate release script contacts Apple's notarization service when a maintainer runs `./build-app.sh --notarize`. This is part of packaging, outside the app runtime. Commands launched through the command helper may have their own network and data behavior.

Report unexpected data storage or disclosure using [Security](SECURITY.md).
