#!/usr/bin/env python3
"""Exercise the real command wrapper; never inspect or rewrite user preferences."""
import os
import json
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time

helper = str(Path(sys.argv[1] if len(sys.argv) > 1 else '.build/debug/codexwave-hook').resolve())
with tempfile.TemporaryDirectory(prefix='codexwave-command-check-') as project:
    def run(*args, input=None):
        return subprocess.run([helper, 'run', '--', *args], cwd=project,
                              input=input, text=True, capture_output=True, timeout=10)

    literal = 'spaces "quotes" $HOME $(never-run) `literal`'
    result = run('/usr/bin/printf', '%s', literal)
    assert (result.returncode, result.stdout, result.stderr) == (0, literal, ''), result
    result = run('/bin/sh', '-c', 'read line; printf "%s" "$line"; printf error >&2; exit 7', input='hello world\n')
    assert (result.returncode, result.stdout, result.stderr) == (7, 'hello world', 'error'), result
    result = run('codexwave-missing-executable-unique')
    assert result.returncode == 127, result

    for sig in (signal.SIGTERM, signal.SIGINT):
        process = subprocess.Popen([helper, 'run', '--', '/bin/sleep', '30'], cwd=project,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, start_new_session=True)
        try:
            time.sleep(0.25)
            # TERM to the wrapper exercises forwarding; INT to the process group simulates Ctrl-C.
            if sig == signal.SIGINT:
                os.killpg(process.pid, sig)
            else:
                process.send_signal(sig)
            process.communicate(timeout=5)
            assert process.returncode == 128 + sig, (sig, process.returncode)
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
    # Remove only handoff records bearing this fixture's unique project label.
    mailbox = Path.home() / 'Library/Application Support/CodexWave'
    for path in mailbox.glob('notify-*.json'):
        try:
            event = json.loads(path.read_text())
            if event.get('agent') == 'command' and event.get('project') == Path(project).name:
                path.unlink()
        except (OSError, ValueError):
            pass
print('PASS: literal arguments, stdin/stdout/stderr, exit 7, missing command 127, TERM 143, Ctrl-C 130')
