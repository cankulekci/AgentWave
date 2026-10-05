# Using CodexWave

This page describes **1.4.1**, the version currently on `main`. For the unreleased 1.4.3 changes, see [Version status](../README.md#version-status).

CodexWave appears in the menu bar. Its menu shows active sessions, the three most recent signals, and controls for the keyboard pattern, intensity, and monitoring. Settings contains **General**, **Signals**, **Profiles**, **Activity**, **Agents**, and **Updates**.

## Activity and results

Each session shows its agent, project-folder name when available, elapsed time, and status. Separate invocations stay separate; a launcher and its child process are grouped into one session.

| Status | Meaning |
| --- | --- |
| Running | A supported process or lifecycle event indicates active work. |
| Needs approval | The Claude integration received a permission or elicitation request. |
| Completed | An integration reported a turn ending, or a wrapped command exited with status zero. |
| Failed | The Claude integration reported an API failure, or a wrapped command exited with a nonzero status or signal. |
| Ended | A watched process exited without reporting a result. |

Completion means the turn or command finished. It does not verify the correctness of the agent's work.

Bare interactive terminals and known background services are ignored by process tracking. Use the supported integration to follow interactive work.

Process tracking also ignores headless runs that another app starts on its own, such as the `agy -p /usage` checks CodexBar runs every few minutes. A matched run is tracked when any of these is true:

- It has a controlling terminal. This covers terminal windows, IDE terminals, tmux, ssh, and agent apps that run their CLIs in a terminal session.
- No app owns it, as with launchd, cron, or a process whose app has quit.
- The app that owns it is a terminal, editor, IDE, or agent host that CodexWave recognizes.

A run without a terminal that belongs to any other app is that app's automation. Runs owned by CodexBar are always ignored, including probes started by its `codexbar` command in a terminal. It never shows as Running and plays no signal when it exits. Each process is checked once, when CodexWave first sees it. To check a process yourself, run `ps -axo pid,tty,command`: `??` in the TTY column means it has no terminal. The Codex hook reports turn completion only; it does not report running turns, approvals, or failures.

Active sessions can be restored after CodexWave restarts. The original process must still be alive with the same process identity. Stale events and state from exited processes are discarded.

## Agent integrations

Install and remove integrations in **Settings → Agents**. Keep CodexWave in Applications so the installed helper path stays valid.

### Pi

Choose **Pi activity integration**. The extension reports Pi's `agent_start` and `agent_settled` events. Run `/reload` in Pi sessions that were already open, or restart them.

The installer manages `~/.pi/agent/extensions/codexwave.ts`. An unrelated file at that path is left unchanged.

### Claude Code

Choose **Claude activity integration**, then restart existing Claude sessions.

| Claude event | CodexWave behavior |
| --- | --- |
| `UserPromptSubmit` | Starts activity tracking |
| `Notification` with `permission_prompt` or `elicitation_dialog` | Marks the session as needing approval |
| Tool events or `ElicitationResult` | Resumes activity and clears pending approval |
| `Stop` | Reports the end of a response |
| `StopFailure` | Reports an API failure |
| `SessionEnd` | Clears the session |

Events identified as belonging to child agents are ignored. CodexWave observes these events; it never approves or blocks a Claude tool.

Installation adds CodexWave's commands to `~/.claude/settings.json`. Removal deletes those commands. Both preserve other hooks and settings, and leave invalid configuration unchanged.

### Codex

Choose **Codex turn hook** for completion signals from interactive Codex sessions. One-shot process tracking works without it.

The hook uses the root-level `notify` setting in `~/.codex/config.toml`. If another command is configured there, CodexWave asks before replacing it and saves the previous assignment in `~/.codex/config.toml.codexwave-backup`. Removing the hook restores that assignment without replacing the rest of the configuration.

## Terminal commands

Choose **Settings → Activity → Install Command Helper**. This creates `~/.local/bin/codexwave` as a link to the bundled helper and leaves an unrelated file at that path unchanged.

With `~/.local/bin` on your `PATH`:

```sh
codexwave run -- swift test
codexwave run -- /bin/sh -c 'make build && make check'
```

You can also use the full path:

```sh
~/.local/bin/codexwave run -- swift test
```

The helper opens CodexWave in the background, runs the command with your terminal's input, output, and environment, and returns its exit status. It preserves argument boundaries and forwards interruption signals. Use an explicit shell for pipes, redirection, or chained commands, as in the second example.

## Signals

**Settings → Signals** controls the default keyboard pattern, intensity, sound, and haptics. **Test** plays the selected pattern. Enable continuous keyboard animation in **General** if you also want a signal while agents run.

**Settings → Profiles** can override those defaults for a particular agent and event. Choose a preset or adjust the channels individually, then use **Preview**. **Reset to Global** removes the override. Available events depend on the agent's integration.

### Focus and ambient light

- **Respect Focus**, in General, silences sound, haptics, and notification requests while Focus is on. Keyboard signals use reduced intensity.
- **Skip signals in bright rooms**, in Signals, filters keyboard light using an approximate ambient-sensor reading. Approval signals are never filtered.
- Test and Preview bypass the ambient filter but still respect Focus.

Open **Last signal details** in the menu, or **Last signal** in Activity settings, to see why a channel was suppressed or unavailable. A skipped light effect does not change the recorded event result.

## Notifications and reminders

**Settings → Activity** offers four options:

| Option | Behavior |
| --- | --- |
| Group nearby completions | Completions arriving together share a signal when their profiles match. Failures and approvals stay separate. |
| Silence completion sound in the owning app | Suppresses completion sound while the identified app is in front. It cannot distinguish terminal tabs. |
| Remind me about pending approvals | Repeats a signal every minute until work resumes, the session ends, or you mute its reminders. |
| Show macOS notifications | Requests notification permission and sends the agent, project name when available, and result to Notification Center. |

**Mute reminders** in a session row affects that session only. It does not grant permission to the agent. macOS controls whether a notification request appears as a banner.

## Software updates

Choose **Check for Updates…** from the menu or **Settings → Updates**. Use your existing GitHub CLI sign-in or a saved repository token. The private channel can check daily; available updates are installed when you choose to restart. See [Updates](updates.md) for connection setup and troubleshooting.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| No keyboard effect | Try Test, confirm you are using a built-in MacBook keyboard, and read Last signal details. Brightness control may be unavailable on your Mac or macOS version. |
| An interactive session is missing | Confirm its agent is enabled and its integration is installed. Reload Pi or restart Claude after installing. The Codex hook reports completion only. |
| No notification banner | Check Show macOS notifications, macOS notification permission, and Focus. |
| `codexwave` is not found | Install the command helper and check `PATH`, or use `~/.local/bin/codexwave`. |

For removal instructions and stored files, see [Privacy](../PRIVACY.md). To report a bug, include your app version, Mac model, macOS version, and the relevant agent and launch mode.
