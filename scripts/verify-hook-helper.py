#!/usr/bin/env python3
"""Exercise the packaged hook helper with an isolated home and check its schema-2 mailbox."""
import json, os, re, subprocess, sys
from pathlib import Path
from tempfile import TemporaryDirectory

helper = Path(sys.argv[1] if len(sys.argv) > 1 else '.build/debug/codexwave-hook').resolve()
if not helper.is_file():
    sys.exit(f'helper not found at {helper}; run `swift build` first')

fixture_home = TemporaryDirectory(prefix='codexwave-hook-check-')
mailbox = Path(fixture_home.name) / 'Library/Application Support/CodexWave'
environment = {**os.environ, 'HOME': fixture_home.name, 'CFFIXED_USER_HOME': fixture_home.name}
environment.pop('GROK_HOOK_EVENT', None)
cwd = '/Users/someone/Projects/fixture-project'
failures = []

def events():
    return {p for p in mailbox.glob('notify-*.json')} if mailbox.exists() else set()

def run(argv, stdin=None, hook_env=None):
    before = events()
    subprocess.run([str(helper), *argv], input=stdin, text=True, env={**environment, **(hook_env or {})},
                   check=True, timeout=10)
    created = sorted(events() - before, key=lambda p: p.stat().st_mtime)
    return created

def check(label, argv, payload, integration, raw_values, expect_state):
    created = run(argv, json.dumps(payload) if payload is not None else None)
    try:
        if len(created) != 1:
            failures.append(f'{label}: expected one event file, got {len(created)}'); return
        text = created[0].read_text()
        event = json.loads(text)
        problems = []
        if event.get('schema') != 2: problems.append('schema != 2')
        if event.get('integration') != integration: problems.append(f"integration {event.get('integration')!r}")
        if event.get('state') != expect_state: problems.append(f"state {event.get('state')!r}")
        if not re.fullmatch(r'[0-9a-f]{16}', str(event.get('session'))): problems.append('session is not a 16-hex hash')
        for key in ('turn', 'request_id', 'parent'):
            if key in event and not re.fullmatch(r'[0-9a-f]{16}', str(event[key])): problems.append(f'{key} not hashed')
        if 'cwd' in event: problems.append('cwd written')
        if event.get('project') not in (None, 'fixture-project'): problems.append(f"project {event.get('project')!r}")
        for value in raw_values + [cwd, '/Users/someone', 'secret']:
            if value in text: problems.append(f'leaks {value!r}')
        if (created[0].stat().st_mode & 0o777) != 0o600: problems.append('permissions are not 0600')
        if problems: failures.append(f'{label}: ' + '; '.join(problems))
        else: print(f'PASS {label}', flush=True)
    finally:
        for p in created: p.unlink(missing_ok=True)

check('claude Stop', ['event', '--source', 'claude'],
      {'hook_event_name': 'Stop', 'session_id': 'claude-sess-raw', 'prompt_id': 'claude-prompt-raw', 'cwd': cwd,
       'stop_hook_active': False, 'last_assistant_message': 'secret answer', 'transcript_path': '/Users/someone/t.jsonl'},
      'claude', ['claude-sess-raw', 'claude-prompt-raw', 'transcript'], 'completed')
check('codex Stop', ['event', '--source', 'codex'],
      {'hook_event_name': 'Stop', 'session_id': 'codex-thread-raw', 'turn_id': 'codex-turn-raw', 'cwd': cwd,
       'last_assistant_message': 'secret answer'},
      'codex', ['codex-thread-raw', 'codex-turn-raw'], 'completed')
check('cursor stop', ['event', '--source', 'cursor'],
      {'hook_event_name': 'stop', 'conversation_id': 'cursor-conv-raw', 'generation_id': 'cursor-gen-raw',
       'workspace_roots': [cwd], 'status': 'aborted'},
      'cursor', ['cursor-conv-raw', 'cursor-gen-raw', 'aborted'], 'cancelled')
check('grok StopFailure', ['event', '--source', 'grok'],
      {'hookEventName': 'StopFailure', 'sessionId': 'grok-sess-raw', 'promptId': 'grok-prompt-raw', 'cwd': cwd,
       'error': 'secret error'},
      'grok', ['grok-sess-raw', 'grok-prompt-raw'], 'failed')
check('antigravity --event Stop', ['event', '--source', 'antigravity', '--event', 'Stop'],
      {'conversationId': 'ag-conv-raw', 'workspacePaths': [cwd], 'executionNum': 4, 'terminationReason': 'model_stop',
       'fullyIdle': True, 'last_assistant_message': 'secret answer'},
      'antigravity', ['ag-conv-raw'], 'completed')
check('legacy --claude entry point', ['--claude'],
      {'hook_event_name': 'Stop', 'session_id': 'claude-legacy-raw', 'cwd': cwd},
      'claude', ['claude-legacy-raw'], 'completed')
check('legacy argv form', [json.dumps({'type': 'agent-turn-complete', 'pid': os.getpid(), 'cwd': cwd, 'last-assistant-message': 'secret'})],
      None, 'codex', [], 'completed')

pi = {'schema': 2, 'integration': 'pi', 'session': 'pi-session-raw', 'pid': os.getpid(), 'cwd': cwd}
pi_command = ['event', '--source', 'pi']
check('pi start', pi_command, {**pi, 'state': 'running'}, 'pi', [pi['session']], 'running')
markers = list(mailbox.glob('active-pi-*.json'))
if len(markers) != 1:
    failures.append(f'pi start: expected one active marker, got {len(markers)}')
else:
    marker = json.loads(markers[0].read_text())
    if marker.get('schema') != 2 or marker.get('state') != 'running':
        failures.append('pi start: active marker has the wrong schema or state')
    if not re.fullmatch(r'active-pi-[0-9a-f]{16}\.json', markers[0].name):
        failures.append('pi start: marker filename must use a hashed session key')
    birth = marker.get('process_start_usec')
    if marker.get('pid') != pi['pid'] or not isinstance(birth, int) or birth <= 0:
        failures.append('pi start: marker is missing process birth identity')

check('pi completed', pi_command, {**pi, 'state': 'completed'}, 'pi', [pi['session']], 'completed')
if list(mailbox.glob('active-pi-*.json')):
    failures.append('pi completed: active marker was not removed')

# Untranslatable input must leave no trace.
for label, source, payload, hook_env in [
    ('cursor beforeShellExecution', 'cursor', {'hook_event_name': 'beforeShellExecution', 'conversation_id': 'c'}, {}),
    ('grok payload on the claude source', 'claude',
     {'hookEventName': 'Stop', 'hook_event_name': 'Stop', 'sessionId': 'grok-raw'}, {}),
    ('terminal session on desktop hook', 'cursor',
     {'hook_event_name': 'stop', 'conversation_id': 'terminal-raw', 'status': 'completed'}, {'GROK_HOOK_EVENT': 'Stop'}),
    ('unknown source', 'skynet', {'hook_event_name': 'Stop'}, {}),
]:
    created = run(['event', '--source', source], json.dumps(payload), hook_env=hook_env)
    if created:
        for p in created: p.unlink(missing_ok=True)
        failures.append(f'{label}: wrote {len(created)} event(s), expected none')
    else:
        print(f'PASS {label} writes nothing', flush=True)

if failures:
    print('\n'.join('FAIL ' + f for f in failures), file=sys.stderr)
    sys.exit(1)
print('Hook helper checks passed.')
