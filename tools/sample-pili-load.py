"""Read short CPU/RSS/temperature samples over ADB without changing playback."""
import argparse
import json
import subprocess
import time
from datetime import datetime, timezone

parser = argparse.ArgumentParser()
parser.add_argument('--serial', required=True)
parser.add_argument('--samples', type=int, default=6)
parser.add_argument('--interval', type=float, default=5)
parser.add_argument('--output')
args = parser.parse_args()
output = open(args.output, 'w', encoding='utf-8') if args.output else None

command = r'''
echo CPU
head -n 1 /proc/stat
echo MEMORY
grep MemAvailable /proc/meminfo
echo THERMAL
cat /sys/class/thermal/thermal_zone0/temp
echo GPU
cat /sys/class/devfreq/ff320000.gpu/load
for p in /proc/[0-9]*; do
    case "$(readlink "$p/exe" 2>/dev/null)" in
        */opt/piliplus/piliplus)
            echo APP
            cat "$p/stat"
            echo STATUS
            grep -E 'VmRSS|VmSwap|Threads' "$p/status"
            echo THREADS
            for t in "$p"/task/*; do cat "$t/stat"; done
            break ;;
    esac
done
'''


def snapshot():
    lines = subprocess.check_output(
        ['adb', '-s', args.serial, 'shell', command], text=True, timeout=15,
    ).replace('\r', '').splitlines()
    result = {'threads': {}}
    section = ''
    for line in lines:
        if not line.strip():
            continue
        if line in {'CPU', 'MEMORY', 'THERMAL', 'GPU', 'APP', 'STATUS', 'THREADS'}:
            section = line
            continue
        if section == 'CPU':
            ticks = list(map(int, line.split()[1:9]))
            result['total'] = sum(ticks)
            result['idle'] = ticks[3] + ticks[4]
        elif section in {'APP', 'THREADS'} and '(' in line:
            end = line.rfind(')')
            fields = line[end + 2:].split()
            pid = line.split()[0]
            process = {
                'name': line[line.find('(') + 1:end],
                'ticks': int(fields[11]) + int(fields[12]),
            }
            if section == 'APP':
                result['app'] = process
                result['pid'] = pid
            else:
                result['threads'][pid] = process
        elif section in {'STATUS', 'MEMORY'}:
            name, value = line.split(':', 1)
            result[name] = value.strip()
        elif section == 'THERMAL':
            result['soc_c'] = int(line) / 1000
        elif section == 'GPU':
            result['gpu'] = line
    return result


previous = snapshot()
for sample in range(args.samples):
    time.sleep(args.interval)
    current = snapshot()
    delta = current['total'] - previous['total']
    result = {
        'sample': sample + 1,
        'sample_utc': datetime.now(timezone.utc).isoformat(),
        'cpu_busy_total_pct': round(100 * (1 - (current['idle'] - previous['idle']) / delta), 1),
        'pid': current.get('pid'),
        'rss': current.get('VmRSS'),
        'swap': current.get('VmSwap'),
        'available': current.get('MemAvailable'),
        'soc_c': current.get('soc_c'),
        'gpu': current.get('gpu'),
    }
    if current.get('pid') == previous.get('pid') and 'app' in current:
        result['piliplus_cpu_total_pct'] = round(
            100 * (current['app']['ticks'] - previous['app']['ticks']) / delta, 1,
        )
        threads = [
            {'name': thread['name'], 'cpu_total_pct': round(
                100 * (thread['ticks'] - previous['threads'][pid]['ticks']) / delta, 1,
            )}
            for pid, thread in current['threads'].items()
            if pid in previous['threads']
        ]
        result['top_threads'] = sorted(threads, key=lambda t: t['cpu_total_pct'], reverse=True)[:5]
    line = json.dumps(result, ensure_ascii=False)
    print(line, flush=True)
    if output:
        output.write(line + '\n')
        output.flush()
    previous = current
if output:
    output.close()
