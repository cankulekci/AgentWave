# Privacy

CodexWave monitors activity locally, without advertising, analytics, or a crash-reporting service. Software updates contact GitHub as described below.

## What the app reads

Process matching reads local process IDs, executable paths, command arguments, and parent process IDs. These are used in memory to recognize agents, group launchers with their children, and attribute a session to the host application or daemon it runs in. When available, the app also reads the final working-folder name and identifies the owning application for foreground sound suppression.

Host integrations connect only to local addresses (loopback or Unix sockets) and read session state from the host's own API or command-line tool. Nothing is sent to a host except the requests needed to read that state.

Optional features read the ambient-light sensor and Focus state. Keyboard effects read and change the built-in keyboard's brightness. Open at Login uses macOS login-item management.

## What stays on your Mac

| Location | Contents |
| --- | --- |
| macOS preferences for `com.codexwave.CodexWave` | Settings, signal profiles, and up to three recent signal records |
| `~/Library/Application Support/CodexWave` | Temporary event files, active-session state, a helper lock file, and the `id-salt` used to hash identifiers |
| macOS Keychain (`com.codexwave.CodexWave.integrations`) | Pairing secrets and tokens for T3 Code and Superset, when those hosts are connected |
| macOS Notification Center | Delivered notifications, when enabled |

A recent signal record contains its time, source, result, short tool or project label, and delivery explanation. Active-session metadata can include the integration, the hosting application or daemon, process ID and birth identity, event and turn-start times, sequence numbers, owning application identifier, and a project-folder name limited to 80 characters. Conversation, turn, request, and parent identifiers are stored only as salted HMAC-SHA256 hashes; the salt is a random file private to your user account and is never transmitted.

CodexWave does not store prompts, assistant responses, tool input or output, raw command lines, full working-directory paths, transcripts, or any tool's raw session identifier.

Event and session files use private file permissions (`0600`). Events are deleted after the app reads them; unconsumed events older than five minutes are discarded. Active-session files support restoration after relaunch and are removed when the session settles or its original process is gone. Project-folder names may still identify your work, even without a full path.

Incoming hook JSON is limited to 1 MiB; stored event and state files are limited to 16 KiB. The mailbox retains at most 256 event/state files from the helper, evicting the oldest pending events first. The app queues at most 64 signals and preserves approval priority when overloaded. Excess signals may be dropped; Last signal details reports queue drops. Oversized inputs and non-regular or symlinked mailbox files are rejected. If the system directory lookup is unavailable, the mailbox still uses the current user's `Library/Application Support/CodexWave`, never a temporary directory.

## Optional integrations

Integrations are installed and removed in **Settings → Agents**. Each one touches only the file or entry listed here, adds or removes only CodexWave's own entries, and refuses to overwrite a file it does not recognize. A file that changes during an edit is left unchanged.

| Integration | Files changed | Behavior |
| --- | --- | --- |
| Claude Code | `~/.claude/settings.json` | Adds or removes CodexWave's hook commands; other hooks and settings preserved |
| Codex | `~/.codex/hooks.json` | Appends CodexWave's hook group last and removes only it; the `notify` setting in `config.toml` is left to its owner |
| Pi | `~/.pi/agent/extensions/codexwave.ts` | Managed extension with a marker line; unrelated files are never overwritten |
| OMP | `~/.omp/agent/extensions/codexwave.ts` | Managed extension |
| Hermes | `~/.hermes/plugins/codexwave/` | Managed plugin directory |
| Antigravity | `~/.gemini/config/hooks.json` | Adds or removes the `codexwave` hook entry; other entries preserved |
| Grok Build Terminal | `~/.grok/hooks/codexwave.json` | A file that belongs entirely to CodexWave |
| Grok Build Desktop | `~/.cursor/hooks.json` | Adds or removes CodexWave's commands and preserves the other entries and the file version |
| OpenCode | `~/.config/opencode/plugins/codexwave.ts` | Managed plugin |
| Paseo | Paseo's plugin directory, `codexwave/` | Managed plugin with its manifest |
| T3 Code, Superset | Keychain items only | Pairing secret or token, removed when you disconnect |
| Orca, Agent Orchestrator | None | Read-only local queries |

If an earlier CodexWave version replaced a Codex notify command, its previous assignment is saved with private permissions in `~/.codex/config.toml.codexwave-backup` and restored when you remove that legacy entry.

The event helper receives agent events, discards their content, hashes identifiers, and saves only the metadata described above. CodexWave does not transmit integration data. Earlier versions offered a terminal-command helper linked at `~/.local/bin/codexwave`; CodexWave removes that link on launch when it points at a CodexWave helper, and leaves any other file there unchanged.

## Notifications

macOS notifications are optional and require permission. They can show the agent, project-folder name, and result. Respect Focus suppresses notification requests while Focus is on.

macOS may retain delivered notifications after CodexWave's history is cleared. Dismiss those separately in Notification Center.

## Remove the app and its data

1. Remove each installed integration in **Settings → Agents** and disconnect hosts. Reload or restart the tools so open sessions pick up the change.
2. Turn off **Open CodexWave at login** in General settings.
3. Quit CodexWave and move `/Applications/CodexWave.app` to the Trash.

You can clear recent signals with **General → Clear Signal History**. To delete all CodexWave preferences after quitting:

```sh
defaults delete com.codexwave.CodexWave
```

Move the remaining `CodexWave` folder in `~/Library/Application Support` to the Trash in Finder. A missing preferences domain or support folder means there is nothing to remove there.

## Software updates

The updater reads the public GitHub feed and downloads a release when you choose to install it. Daily checks are enabled by default and can be turned off in **Settings → Updates**. Installation requires your choice to install and restart.

The app does not use a GitHub account, read GitHub CLI credentials, or store update access tokens. Versions 1.4.0 and 1.4.1 offered an optional Keychain token; the app attempts to remove that legacy credential on startup. Your separate GitHub CLI sign-in is unchanged.

GitHub receives normal connection information, including your IP address. CodexWave does not send agent activity, project names, prompts, or a Sparkle system profile. Update preferences, the last check time, and a short status message stay in local preferences. Sparkle temporarily caches downloaded updates under the user's Library/Caches directory.

Feeds and archives are verified against the public signing key embedded in the app. A failed signature stops the update. The feed uses raw.githubusercontent.com; archive requests use github.com and may redirect to GitHub's asset storage. These requests do not include authentication credentials.

## Development tools

The separate release script contacts Apple's notarization service when a maintainer runs `./build-app.sh --notarize`. This is part of packaging, outside the app runtime.

Report unexpected data storage or disclosure using [Security](SECURITY.md).
