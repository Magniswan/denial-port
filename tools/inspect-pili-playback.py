"""Query playback counters through the pen's private local mpv socket."""
import argparse
import json
import socket
import subprocess
import time

parser = argparse.ArgumentParser()
parser.add_argument('--serial', required=True)
parser.add_argument('--samples', type=int, default=1)
parser.add_argument('--interval', type=float, default=5)
args = parser.parse_args()

def adb(*values):
    result = subprocess.run(['adb', '-s', args.serial, *values],
                            capture_output=True, text=True, timeout=10)
    if result.returncode:
        raise RuntimeError(result.stderr.strip())
    return result.stdout.strip()

paths = adb('shell', "ls /userdisk/denial/run/piliplus-mpv-*.sock 2>/dev/null").split()
active = []
for path in paths:
    pid = path.rsplit('-', 1)[-1].removesuffix('.sock')
    if not pid.isdigit():
        continue
    target = adb('shell', f'readlink /proc/{pid}/exe 2>/dev/null')
    if target.endswith('/opt/piliplus/piliplus'):
        active.append(path)
if len(active) != 1:
    raise RuntimeError(f'Expected one active player socket, found {len(active)}')
port = adb('forward', 'tcp:0', 'localfilesystem:' + active[0])
keys = ['hwdec-current', 'pause', 'paused-for-cache', 'time-pos', 'duration',
        'demuxer-cache-duration', 'cache-buffering-state', 'cache-speed',
        'frame-drop-count', 'decoder-frame-drop-count', 'avsync',
        'video-params/w', 'video-params/h', 'video-out-params/dw', 'video-out-params/dh']
try:
    with socket.create_connection(('127.0.0.1', int(port)), timeout=5) as connection:
        stream = connection.makefile('rwb', buffering=0)
        request_id = 0
        for index in range(args.samples):
            result = {'sample': index + 1}
            for key in keys:
                request_id += 1
                stream.write((json.dumps({'command': ['get_property', key],
                                          'request_id': request_id}) + '\n').encode())
                while True:
                    line = stream.readline()
                    if not line:
                        raise RuntimeError('Player closed the IPC socket')
                    response = json.loads(line)
                    if response.get('request_id') == request_id:
                        result[key] = response.get('data')
                        break
            print(json.dumps(result), flush=True)
            if index + 1 < args.samples:
                time.sleep(args.interval)
finally:
    adb('forward', '--remove', 'tcp:' + port)
