"""Exercise the actual shell transaction with a fake firmware control socket CLI."""
import json
import os
from pathlib import Path
import subprocess
import tempfile

helper = Path(__file__).resolve().parents[1] / 'amr/pen-wifi.sh'
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    trace = root / 'trace'
    client = root / 'wpa_cli'
    client.write_text('''#!/usr/bin/python3
import json, os, sys
args = sys.argv[5:]
with open(os.environ['TRACE'], 'a') as file: file.write(json.dumps(args) + '\\n')
if args[0] == os.environ.get('FAIL_ACTION'): print('FAIL')
elif args[0] == 'add_network': print('7')
elif args[0] == 'ping': print('PONG')
else: print('OK')
''')
    client.chmod(0o700)
    (root / 'ip').write_text('#!/bin/sh\nexit 0\n')
    (root / 'ip').chmod(0o700)
    secret = root / 'secret'
    secret.write_text('''#!/usr/bin/python3
import sys
key = sys.stdin.readline().strip()
sys.exit(0 if len(key) == 64 and all(c in '0123456789abcdef' for c in key) else 1)
''')
    secret.chmod(0o700)
    env = dict(os.environ, PATH=f'{root}:/usr/bin:/bin', TRACE=str(trace),
               DENIAL_WIFI_SECRET_HELPER=str(secret))

    def run(*args, password='', failure=''):
        trace.write_text('')
        result = subprocess.run(['/bin/sh', str(helper), *args], env=dict(env, FAIL_ACTION=failure),
                                input=password, text=True, capture_output=True, timeout=10)
        commands = [json.loads(line) for line in trace.read_text().splitlines()]
        return result, commands

    result, commands = run('connect', '54657374', 'open', 'Test')
    assert result.returncode == 0, result.stderr
    assert ['set_network', '7', 'key_mgmt', 'NONE'] in commands
    assert commands[-2:] == [['select_network', '7'], ['save_config']]
    result, commands = run('connect', '54657374', 'wpaPersonal', 'Test', password='f' * 64 + '\n')
    assert result.returncode == 0, result.stderr
    assert 'f' * 64 not in trace.read_text()
    result, commands = run('connect', '54657374', 'open', 'Test', failure='set_network')
    assert result.returncode != 0
    assert commands[-1] == ['remove_network', '7']
    result, commands = run('connect', '54657374', 'open', 'Test', failure='save_config')
    assert result.returncode == 74
    result, commands = run('connect', 'xx; touch /tmp/no', 'open', 'Test')
    assert result.returncode == 64 and not commands
    result, commands = run('connect-saved', '1; reboot')
    assert result.returncode == 64 and not commands
print('Firmware Wi-Fi transaction, open/WPA, cleanup, save errors and argument rejection passed')
