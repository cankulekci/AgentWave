CodexWave 1.5.0 has 14 integrations for Claude Code, Codex, Pi, OMP, Hermes, Antigravity, Grok Build Desktop and Terminal, OpenCode, and the hosts T3 Code, Orca, Superset, Paseo, and Agent Orchestrator.

- Each conversation is tracked by the tool's own identifier, so several sessions inside one process or host stay separate. Approvals are tracked per request.
- Approval and input rows can bring the source app to the front. Requests from sub-agents appear separately and can interrupt completion feedback.
- New states: Waiting for input, Cancelled, Finishing, and Connection lost. Profiles can customize the new events.
- Sessions inside a host appear as "Host · Agent · project" and follow the host's switch in Settings → Agents.
- Claude Code and Codex turns that end normally are recorded as Completed. Ended now means a process exited without reporting a result.
- Codex activity comes from hooks in ~/.codex/hooks.json; the notify setting is left to whichever tool owns it.
- Integrations show "Live verified" only after a real session has reported through them.
- Updates use public GitHub downloads without an account or token. If you have the 1.4.1 preview, install the new version from Releases once to switch update channels.
- Keyboard effects return more smoothly to your previous brightness. If the app exits mid-effect, it restores your keyboard settings on the next launch.

Removed: the terminal command helper (`codexwave run`) and its ~/.local/bin link. CodexWave removes its own link on first launch and leaves unrelated files alone.
