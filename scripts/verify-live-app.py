#!/usr/bin/env python3
"""Explicit installed-app smoke check. Restarts CodexWave and adds fixture activity to its local history.

Requires the installed app at /Applications/CodexWave.app with Monitoring on and the Claude Code
integration enabled. Events are fed through the installed helper exactly as Claude Code would
(hook JSON on standard input from a process whose ancestor is named `claude`)."""
import json, os, plistlib, subprocess, tempfile, time
from pathlib import Path
helper = '/Applications/CodexWave.app/Contents/MacOS/codexwave-hook'
mailbox = Path.home() / 'Library/Application Support/CodexWave'


def history():
    prefs = plistlib.loads(subprocess.check_output(['/usr/bin/defaults', 'export', 'com.codexwave.CodexWave', '-']))
    return json.loads(prefs.get('recentCompletions', b'[]'))


def wait_for(label, kind, after=0):
    deadline = time.monotonic() + 18
    while time.monotonic() < deadline:
        found = [r for r in history() if r['detail'].endswith(label) and r['kind'] == kind and r['date'] > after]
        if found:
            return found[0]
        time.sleep(.25)
    raise AssertionError('No ' + kind + ' record for fixture ' + label)


def claude_markers():
    return sorted(mailbox.glob('active-claude-*.json'), key=lambda p: p.stat().st_mtime)


with tempfile.TemporaryDirectory(prefix='CodexWave-claude-protocol-') as project:
    label = Path(project).name
    executable = Path(project) / 'claude'
    sdk = subprocess.check_output(['/usr/bin/xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
    subprocess.run(['/usr/bin/xcrun', '--sdk', 'macosx', 'clang', '-isysroot', sdk,
                    str(Path(__file__).parent / 'fixtures/claude-hook-host.c'), '-o', str(executable)], check=True)
    before = set(claude_markers())
    session = subprocess.Popen([str(executable), helper], cwd=project, stdin=subprocess.PIPE, text=True)
    session_id = 'fixture-session-' + label

    def send(name, **extra):
        session.stdin.write(json.dumps({'hook_event_name': name, 'cwd': project, 'session_id': session_id, **extra}) + '\n')
        session.stdin.flush()

    def marker():
        new = [m for m in claude_markers() if m not in before]
        return new[-1] if new else None

    def wait_marker(state):
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            m = marker()
            try:
                if m and json.loads(m.read_text())['state'] == state:
                    return m
            except (OSError, ValueError, KeyError):
                pass
            time.sleep(.1)
        raise AssertionError('marker ' + state)

    try:
        send('UserPromptSubmit', prompt_id='turn-1')
        active = wait_marker('running')
        text = active.read_text()
        assert json.loads(text)['schema'] == 2
        assert session_id not in text and project not in text, 'raw identifiers or paths must not reach disk'
        print('PASS schema-2 marker with hashed identifiers', flush=True)
        send('Notification', notification_type='permission_prompt', message='fixture message discarded')
        wait_marker('waiting_approval')
        approval = wait_for(label, 'approval')
        assert 'fixture message' not in active.read_text()
        print('PASS Claude stdin adapter, ancestor identity and approval delivery', flush=True)
        subprocess.run(['/usr/bin/pkill', '-x', 'CodexWave'], check=True)
        subprocess.run(['/usr/bin/open', '/Applications/CodexWave.app'], check=True)
        restored = wait_for(label, 'approval', after=approval['date'])
        print('PASS pending approval restored and signalled after app restart', flush=True)
        send('PostToolUse')
        wait_marker('running')
        send('Stop', stop_hook_active=True)
        wait_marker('finishing')
        send('Stop', stop_hook_active=False)
        wait_for(label, 'success')
        assert marker() is None or not marker().exists()
        print('PASS continuing stop hook shows finishing; final stop completes and clears the marker', flush=True)
    finally:
        session.stdin.close()
        session.wait(timeout=5)
        for m in claude_markers():
            if m not in before:
                m.unlink()
print('Installed event-path checks passed.', flush=True)
