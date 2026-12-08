"""Build an isolated Debian ARM64 SDK; never install target packages on host."""
import concurrent.futures
import hashlib
import os
from pathlib import Path
import re
import subprocess
import sys
import urllib.request

workspace = Path(__file__).resolve().parents[2]
cache = workspace / 'downloads/pili-arm64'
cache.mkdir(exist_ok=True)
root = Path('/opt/pen-mobile-build/sysroot')
root.mkdir(parents=True, exist_ok=True)
packages = {}
for paragraph in (workspace / 'downloads/bookworm-arm64-Packages').read_text().split('\n\n'):
    fields = {}
    for line in paragraph.splitlines():
        if line and not line[0].isspace() and ': ' in line:
            key, value = line.split(': ', 1)
            fields[key] = value
    if 'Package' in fields:
        packages[fields['Package']] = fields

requested = ['libgtk-3-dev', 'libasound2-dev', 'libasound2-plugins', 'libmpv-dev', 'libwebkit2gtk-4.1-dev', 'libsysprof-4-dev',
             'libxi-dev', 'libjson-glib-dev', 'libstdc++-12-dev', 'libgcc-12-dev', 'libc6-dev']
audio_only = '--only-audio' in sys.argv
if audio_only: requested = ['libasound2-plugins']
codecs_only = '--only-codecs' in sys.argv
if codecs_only: requested = ['libdav1d-dev', 'libwebp-dev']
selected = {}
def select(name):
    if name in selected: return
    info = packages.get(name)
    if not info: raise ValueError(f'Missing ARM64 package: {name}')
    selected[name] = info
    for dep in (info.get('Pre-Depends', '') + ',' + info.get('Depends', '')).split(','):
        alternatives = [re.split(r'[\s(:]', item.strip())[0] for item in dep.split('|') if item.strip()]
        if not alternatives: continue
        candidate = next((name for name in alternatives if name in packages), None)
        if candidate: select(candidate)
        else: print('virtual dependency:', dep, flush=True)
for name in requested: select(name)

def fetch(info):
    file = cache / Path(info['Filename']).name
    digest = info['SHA256']
    if not file.exists() or hashlib.sha256(file.read_bytes()).hexdigest() != digest:
        with urllib.request.urlopen('https://deb.debian.org/debian/' + info['Filename'], timeout=90) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != digest: raise ValueError('Hash mismatch: ' + str(file))
        file.write_bytes(data)
    return file

print(f'Staging {len(selected)} verified ARM64 packages', flush=True)
with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
    files = list(pool.map(fetch, selected.values()))
for file in files:
    subprocess.run(['dpkg-deb', '-x', file, root], check=True)
(cache / ('inventory-codecs.tsv' if codecs_only else 'inventory-audio.tsv' if audio_only else 'inventory.tsv')).write_text(''.join(
    f"{p['Package']}\t{p['Version']}\t{p['SHA256']}\t{Path(p['Filename']).name}\n"
    for p in selected.values()))
print('ARM64 sysroot ready:', root, flush=True)
