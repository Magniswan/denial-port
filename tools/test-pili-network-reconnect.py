"""Test actual device libmpv against a loopback-only, truncated HTTP response."""
import argparse
import json
import re
import subprocess
from pathlib import Path

parser = argparse.ArgumentParser()
parser.add_argument('--serial', required=True)
parser.add_argument('--fixture', type=Path, required=True)
parser.add_argument('--probe', type=Path, required=True)
parser.add_argument('--server', type=Path, required=True)
parser.add_argument('--output', type=Path, required=True)
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=True)


def adb(*command):
    return subprocess.run(['adb', '-s', args.serial, *command],
                          capture_output=True, text=True, timeout=50)


for local, remote in [(args.probe, '/tmp/pili-reconnect-probe'),
                      (args.server, '/tmp/pili-http-fixture'),
                      (args.fixture, '/tmp/pili-hwdec-smoke.mp4')]:
    pushed = adb('push', str(local), remote)
    if pushed.returncode:
        raise RuntimeError(pushed.stderr)

options = ('reconnect=1,reconnect_on_network_error=1,'
           'reconnect_on_http_error=5xx,reconnect_delay_max=3')
outcomes = {}
for trial, suffix in [('control', ' reconnect=0,reconnect_on_network_error=0'),
                      ('reconnect', ' ' + options)]:
    command = f'''
desktop=/userdisk/denial/current/desktop-apps
bundle=$desktop/opt/piliplus
export LD_LIBRARY_PATH=$bundle/rk-codecs:$bundle/lib:$desktop/usr/lib/aarch64-linux-gnu:$desktop/lib/aarch64-linux-gnu
chmod 755 /tmp/pili-reconnect-probe /tmp/pili-http-fixture
/tmp/pili-http-fixture /tmp/pili-hwdec-smoke.mp4 >/tmp/pili-http-fixture-{trial}.log 2>&1 &
server=$!
trap 'kill "$server" 2>/dev/null || :' EXIT
sleep 0.2
port=$(sed -n 's/^FIXTURE_PORT=//p' /tmp/pili-http-fixture-{trial}.log)
test -n "$port" || exit 70
PILI_PROBE_SECONDS=4 timeout -k 2 35 /tmp/pili-reconnect-probe http://127.0.0.1:$port/fixture.mp4 rkmpp-copy{suffix}
code=$?
echo PILI_PROBE_EXIT=$code
cat /tmp/pili-http-fixture-{trial}.log
'''
    result = adb('shell', command)
    log = result.stdout + result.stderr
    (args.output / f'{trial}.log').write_text(log, encoding='utf-8')
    status = re.search(r'PILI_PROBE_EXIT=(\d+)', log)
    outcomes[trial] = {
        'exit': int(status[1]) if status else None,
        'played_and_seek_recovered': 'MPV_SEEK_RECOVERED=rkmpp-copy' in log,
        'requests': list(map(int, re.findall(r'REQUEST_OFFSET=(\d+)', log))),
    }

print(json.dumps(outcomes, indent=2))
(args.output / 'results.json').write_text(json.dumps(outcomes, indent=2), encoding='utf-8')
assert not outcomes['control']['played_and_seek_recovered'], 'Fixture did not reproduce the disconnect'
assert outcomes['reconnect']['exit'] == 0 and outcomes['reconnect']['played_and_seek_recovered']
assert any(offset >= 200_000 for offset in outcomes['reconnect']['requests']), 'No byte-range resume'
