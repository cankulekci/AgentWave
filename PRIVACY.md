# Privacy

CodexWave is designed to work locally. The app has no account system, advertising, analytics SDK, crash-reporting SDK, or app-authored network client.

## Data CodexWave observes

CodexWave samples the local process table to identify supported coding-agent executables and wrappers. Matching uses process identifiers, executable paths, and command arguments in memory. Raw process paths and command lines are not written to CodexWave's history. Bare interactive agent processes and known persistent automation transports are excluded because they can remain open while idle. Process lifetime is treated as activity only for explicit one-shot invocations; Pi uses lifecycle events instead.

When enabled, the ambient-light filter reads the sensor value exposed by IOKit. Keyboard control reads and writes the built-in keyboard's brightness state through local macOS frameworks. Respect Focus asks macOS for the current Focus state. Open at Login is managed by macOS through `SMAppService`.

## Optional local integrations

The Pi integration is opt-in and manages only `~/.pi/agent/extensions/codexwave.ts`. It reports Pi's `agent_start`, `agent_settled`, and active-session shutdown events to the bundled helper. If an unrelated file already exists at that exact path, CodexWave refuses to overwrite or remove it.

The Codex hook is also opt-in and updates `~/.codex/config.toml` only after the user chooses to install it. If another notify command is configured, the app asks before replacement and keeps a mode-`0600` backup of that assignment at `~/.codex/config.toml.codexwave-backup`.

The bundled hook sanitizes every event before local handoff. It keeps only:

- the recognized event type; and
- the agent name, process identifier, and process-birth identifier for active Pi lifecycle state; and
- the final project-folder name, limited to 80 characters, when one is available.

Prompt text, assistant text, and absolute working-directory paths are discarded. Each sanitized event is written to a unique mode-`0600` file in `~/Library/Application Support/CodexWave`, consumed by the app, and deleted. While a Pi turn is active, a separate metadata-only state file is retained there so CodexWave can restore the correct status after relaunch; both the PID and process-birth identifier must still match, and the file is removed when Pi settles or the original process no longer exists. Stale handoff files are removed when the listener starts. Integration data is not transmitted over the network.

## Data stored on the Mac

CodexWave stores preferences and at most the three recent activity records visible in the menu in the standard macOS preferences container for `com.codexwave.CodexWave`. Activity records contain a timestamp, signal type, source, and a short agent or project label. They do not contain prompts or assistant responses.

`~/Library/Application Support/CodexWave` is used for short-lived handoff files and active Pi state. A Codex configuration backup exists only when the app preserved a previous notify configuration.

## Remove local data

Before uninstalling, remove the Pi integration and Codex hook from CodexWave Settings so the managed Pi file is removed and any previous Codex notify configuration can be restored. Then turn off Open at Login, quit the app, and move it to the Trash.

Preferences can be removed with:

```bash
defaults delete com.codexwave.CodexWave
```

The remaining `CodexWave` folder under `~/Library/Application Support` can be moved to the Trash in Finder.

## Network behavior

The app runtime does not send observed process, project, Focus, ambient-light, keyboard, or activity data anywhere. The separate release script contacts Apple's notarization service only when a maintainer explicitly runs `./build-app.sh --notarize`.

Privacy behavior is part of the repository source. If the implementation and this document ever disagree, treat that as a bug and report it through the process in [SECURITY.md](SECURITY.md).
