#!/usr/bin/env python3
"""Explicit installed-app smoke check. Restarts CodexWave and adds fixture activity to its local history."""
import json, os, plistlib, shlex, shutil, subprocess, tempfile, time
from pathlib import Path
helper='/Applications/CodexWave.app/Contents/MacOS/codexwave-hook'
mailbox=Path.home()/'Library/Application Support/CodexWave'

def history():
    prefs=plistlib.loads(subprocess.check_output(['/usr/bin/defaults','export','com.codexwave.CodexWave','-']))
    return json.loads(prefs.get('recentCompletions',b'[]'))

def wait_for(label,kind,after=0):
    deadline=time.monotonic()+18
    while time.monotonic()<deadline:
        found=[r for r in history() if r['detail'].endswith(label) and r['kind']==kind and r['date']>after]
        if found:return found[0]
        time.sleep(.25)
    raise AssertionError('No '+kind+' record for fixture '+label)

with tempfile.TemporaryDirectory(prefix='CodexWave-live-') as project:
    label=Path(project).name
    command=subprocess.run([helper,'run','--','/bin/sh','-c','sleep 1; exit 7'],cwd=project)
    assert command.returncode==7
    failure=wait_for(label,'failure')
    assert failure.get('deliveryNote')
    print('PASS installed command failure recorded with delivery explanation',flush=True)
    jobs=[subprocess.Popen([helper,'run','--','/bin/sleep','0.2'],cwd=project) for _ in range(2)]
    assert all(job.wait()==0 for job in jobs)
    complete=wait_for(label,'success')
    assert 'Grouped with' in complete['deliveryNote'],complete
    print('PASS simultaneous command completions grouped without losing outcome',flush=True)

with tempfile.TemporaryDirectory(prefix='CodexWave-claude-protocol-') as project:
    label=Path(project).name
    executable=Path(project)/'claude'
    sdk = subprocess.check_output(['/usr/bin/xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
    subprocess.run(['/usr/bin/xcrun', '--sdk', 'macosx', 'clang', '-isysroot', sdk, str(Path(__file__).parent / 'fixtures/claude-hook-host.c'), '-o', str(executable)],check=True)
    session=subprocess.Popen([str(executable),helper],cwd=project,stdin=subprocess.PIPE,text=True)
    marker=mailbox/f'active-claude-{session.pid}.json'
    def send(name,**extra):
        session.stdin.write(json.dumps({'hook_event_name':name,'cwd':project,**extra})+'\n')
        session.stdin.flush()
    def wait_marker(kind):
        deadline=time.monotonic()+5
        while time.monotonic()<deadline:
            try:
                if json.loads(marker.read_text())['type']==kind:return
            except (OSError,ValueError):pass
            time.sleep(.1)
        raise AssertionError('marker '+kind)
    try:
        send('UserPromptSubmit')
        wait_marker('codexwave-agent-start')
        send('Notification',notification_type='permission_prompt',message='fixture message discarded')
        wait_marker('codexwave-approval-requested')
        approval=wait_for(label,'approval')
        assert 'fixture message' not in marker.read_text()
        print('PASS Claude stdin adapter, ancestor identity and approval delivery',flush=True)
        subprocess.run(['/usr/bin/pkill','-x','CodexWave'],check=True)
        subprocess.run(['/usr/bin/open','/Applications/CodexWave.app'],check=True)
        restored=wait_for(label,'approval',after=approval['date'])
        print('PASS pending approval restored and signalled after app restart',flush=True)
        send('PostToolUse')
        wait_marker('codexwave-agent-resumed')
        send('Stop')
        wait_for(label,'ended')
        assert not marker.exists()
        print('PASS resume and response end clear the active marker',flush=True)
    finally:
        session.stdin.close()
        session.wait(timeout=5)
        if marker.exists():marker.unlink()
print('Installed event-path checks passed.',flush=True)
