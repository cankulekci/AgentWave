# Using CodexWave

## Appearance

CodexWave uses a dark appearance independently of the macOS theme. The menu keeps its native macOS surface; settings navigation uses Liquid Glass on macOS 26 and later. Older supported systems use a standard material. Reduce Transparency and Increase Contrast remain available through macOS accessibility settings.

Resize Settings to give descriptions more room. In the menu, approvals and running tasks appear before recent signals and keyboard controls. Long project names wrap, and overflowing content scrolls while Settings and Quit remain available at the bottom.

CodexWave appears in the menu bar. Its menu shows active sessions, the three most recent signals, and controls for the keyboard pattern, intensity, and monitoring. Settings contains **General**, **Signals**, **Profiles**, **Activity**, **Agents**, and **Updates**. Approvals, input requests, running work, and lost connections are listed in that order.

## Activity and results

Each session shows its tool, project-folder name when available, elapsed time, and status. Sessions are identified by the tool's own conversation identifier, so several conversations inside one process, host, or daemon stay separate. A launcher and its child process are grouped into one session. Sessions that run inside a host appear as **Host · Agent · project**.

On approval and input rows, **Show App** brings the identified terminal or host app to the front when it is running. It focuses the app's window without selecting a particular tab or conversation.

| Status | Meaning |
| --- | --- |
| Running | The integration reported active work, or a supported one-shot process is alive. |
| Needs approval | The tool is waiting for a permission decision. Each request is tracked; resolving one leaves the others waiting. |
| Waiting for input | The tool asked the user a question or is idle waiting for a prompt. |
| Finishing | The turn reached a stop point that a hook may still continue. The result is reported when the tool confirms it. |
| Completed | The integration reported that the turn finished. |
| Failed | The integration reported an API or run failure. A single failing tool call is not a failure. |
| Cancelled | The user interrupted the turn or the tool stopped it without a result. |
| Ended | A watched process exited without reporting a result. |
| Connection lost | A host stopped answering. No result is assumed. |

Completion means the turn finished. It does not verify the correctness of the agent's work. A timeout never turns into a result.

Bare interactive terminals, open windows, and known background services are ignored by process tracking. Use the integration to follow interactive work. Sub-agents are counted under their parent. Their approval and input requests get their own rows and signals, while the parent supplies the completion signal.

Process tracking also ignores headless runs that another app starts on its own, such as the `agy -p /usage` checks CodexBar runs every few minutes. A matched run is tracked when any of these is true:

- It has a controlling terminal. This covers terminal windows, IDE terminals, tmux, ssh, and agent apps that run their CLIs in a terminal session.
- No app owns it, as with launchd, cron, or a process whose app has quit.
- The app that owns it is a terminal, editor, IDE, agent host, or host integration that CodexWave recognizes.

A run without a terminal that belongs to any other app is that app's automation. Runs owned by CodexBar are always ignored, including probes started by its `codexbar` command in a terminal. It never shows as Running and plays no signal when it exits. Each process is checked once, when CodexWave first sees it. To check a process yourself, run `ps -axo pid,tty,command`: `??` in the TTY column means it has no terminal.

Active sessions are restored after CodexWave restarts while the original process is alive with the same identity. Stale events and state from exited processes are discarded.

## Integrations

Install, update, and remove integrations in **Settings → Agents**. Each row shows the file it manages, the events it can report, and its status. **Live verified** appears only after a real session reported through the integration. Keep CodexWave in Applications so the installed helper path stays valid; release builds refuse to install hooks from a development build.

Installation adds only CodexWave's own entries and preserves other hooks and settings. Removal deletes only those entries. A file that changes while CodexWave is editing it is left unchanged.

| Tool | What CodexWave manages | Notes |
| --- | --- | --- |
| Claude Code | Hook commands in `~/.claude/settings.json` | `UserPromptSubmit`, tool events, `PermissionRequest`, `Notification` (permission, elicitation, input, idle), `SubagentStart/Stop`, `Stop`, `StopFailure`, `SessionEnd`. A `Stop` with an active stop hook shows Finishing. Grok also runs these hooks; CodexWave ignores Grok payloads here. Restart open sessions after installing. |
| Codex | Hook commands in `~/.codex/hooks.json` | `UserPromptSubmit`, tool events, `PermissionRequest`, `SubagentStart/Stop`, `Stop`, `Interrupt` (Cancelled), `SessionEnd`. Codex requires you to trust the hook with `/hooks`; trust is recorded by index, so CodexWave's group is always appended last. The `notify` setting in `config.toml` is left to whichever tool owns it. |
| Pi | `~/.pi/agent/extensions/codexwave.ts` | `agent_start`, `agent_before_settle` (Finishing), `agent_settled` (result), `session_shutdown`. Run `/reload` in open sessions. |
| OMP | `~/.omp/agent/extensions/codexwave.ts` | `agent_start`, `agent_end` (skipped while `willContinue`), session events. Main and sub-sessions in one process are separate. |
| Hermes | `~/.hermes/plugins/codexwave/` | `pre_llm_call`, approval observers, `on_session_end` (turn result), finalization and reset. Works for the CLI and the gateway. A retried API error is not a failure. |
| Antigravity | `~/.gemini/config/hooks.json`, key `codexwave` | `PreInvocation`, tool events, `Stop` with its termination reason. `PostInvocation` is one model call, not the task. Antigravity has no approval event. |
| Grok Build Terminal | `~/.grok/hooks/codexwave.json` | `UserPromptSubmit`, tool events, `Notification` (permission), sub-agent events, `Stop`, `StopFailure`, `SessionEnd`. Legacy versions also report `StopCancelled`. |
| Grok Build Desktop | `~/.cursor/hooks.json` | `beforeSubmitPrompt`, tool results, `afterAgentResponse`, `stop`, and `sessionEnd`. |
| OpenCode | `~/.config/opencode/plugins/codexwave.ts` | One plugin for V1 (`event` hook) and V2 (`ctx.event.subscribe`). Session, permission, and error events; V2 takes a snapshot on load because missed events are not replayed. |
| T3 Code | Local orchestration API | Pair with the code T3 Code shows. CodexWave checks the contract version before subscribing and reconnects with the last sequence number. Read-only scope. |
| Orca | `orca worktree ps --json` | Polled every 2 s while agents work and every 5 s when idle. Orca must be running; an open terminal is not running work. |
| Superset | Local host API and native chat | Terminal sessions are used for attribution; their state comes from the agent's own integration. A terminal `Stop` is recorded as Ended because it can be an interruption. |
| Paseo | Daemon plugin `paseo-plugin.json` and `index.server.ts` | Turn start, end (completed, failed, cancelled), and permission events. Enable the plugin in Paseo after installing. |
| Agent Orchestrator | Local REST and server-sent events | `needs_input` shows Waiting for input, not an approval. Pull-request and CI status are ignored. |

CodexWave observes these events; it never approves, blocks, or sends anything to a tool.

### Finishing setup

Each row in **Settings → Agents** shows a **Next** line with the one thing left to do, and **Setup steps** lists every step. These are the steps CodexWave cannot take for you:

| Tool | What you do |
| --- | --- |
| Codex | Open Codex, type `/hooks`, and trust the CodexWave hooks. Codex never runs an untrusted hook and asks again whenever a hook changes. |
| T3 Code | In T3 Code, open Settings, create a pairing link, choose **Copy link**, paste it into the T3 Code row, and press **Pair**. The bare token from **Copy code only** also works. The credential is stored in your Keychain. |
| Orca | Keep Orca running. Agents appear only when they run in an Orca workspace, so add a repository in Orca if it has none. |
| Agent Orchestrator | Open the Agent Orchestrator app; it starts the local service CodexWave reads. Finished turns show as **Ended** because Agent Orchestrator does not report success. |
| Superset | Open the Superset app and press **Connect**. Install the integration of the agent you run inside Superset as well, for exact results. |
| Hermes | Run `hermes plugins enable codexwave` once, then restart Hermes (and `hermes gateway restart` if you use the gateway). |
| Paseo | Run `paseo plugin install ~/.paseo/plugins/codexwave` once, then enable or reload the plugin in Paseo's Settings → Plugins. Requires Paseo 0.8 or later. |
| Pi | Run `/reload` in Pi sessions that were already open. |
| Claude Code, OMP, Antigravity, OpenCode | Restart sessions that were already open. |
| Grok Build Desktop | Start a task. If the hooks have not loaded, restart the session. If the row shows **Update**, press it to refresh an earlier CodexWave hook. |
| Grok Build Terminal | Start a task in `grok`. |

A row shows **Live verified** after the first real event from that tool. Until then, a problem is most often a step from this table that has not been done yet.

### Hosts and agents together

When an agent runs inside a host, its own integration and the host both report. CodexWave links them by the agent's session identifier or by the owning application and process, never by folder name or timing. The host's switch governs sessions inside it; the agent's switch governs sessions started directly. One result produces one signal.

## Signals

**Settings → Signals** controls the default keyboard pattern, intensity, sound, and haptics. **Test Keyboard Signal** plays the selected pattern. Enable continuous keyboard animation in **General** if you also want a signal while agents run.

**Settings → Profiles** can override those defaults for a particular integration and event (Completion, Failure, Cancelled, Needs approval, Waiting for input). Choose a preset or adjust the channels individually, then use **Preview Signal**. **Reset to Global** removes the override. Available events depend on the agent's integration.

### Focus and ambient light

- **Respect Focus**, in General, silences sound, haptics, and notification requests while Focus is on. Keyboard signals use reduced intensity.
- **Skip keyboard effects in bright rooms**, in Signals, pauses all keyboard effects, including running waves, when the sensor reaches the chosen limit. The default is 150 lux, a CodexWave setting, not a verified Apple threshold. macOS suppression is also respected.
- Test, Preview, and approval lights respect the same protection. Sound, haptics, and notifications keep their existing settings. A running effect stops and returns control to macOS when the room brightens; running waves can resume when it darkens. Unavailable sensor readings pause light effects while protection is enabled.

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

Choose **Check for Updates…** from the menu or **Settings → Updates**. No account or token is required. The app can check daily; available updates are installed when you choose to restart. Online checks require the repository and releases to be public. See [Updates](updates.md) for details.

## Troubleshooting

| Symptom | Check |
| --- | --- |
| No keyboard effect | Try Test, confirm you are using a built-in MacBook keyboard, and read Last signal details. Brightness control may be unavailable on your Mac or macOS version. |
| An interactive session is missing | Confirm the tool is enabled and its integration is installed. Reload or restart the tool after installing. If it runs inside a host, the host's switch must be on. |
| A hosted session shows twice | Install the agent's own integration and switch the host on; CodexWave links the rows by session identifier or process. Report the tool versions if two rows remain. |
| Codex hooks do nothing | Run `/hooks` in Codex and trust the CodexWave hook. Trust is tied to the hook's hash. |
| No notification banner | Check Show macOS notifications, macOS notification permission, and Focus. |

For removal instructions and stored files, see [Privacy](../PRIVACY.md). To report a bug, include your app version, Mac model, macOS version, and the relevant agent and launch mode.
