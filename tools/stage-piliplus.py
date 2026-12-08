"""Collect the compiled app and its verified ARM64 runtime into a directory."""
from pathlib import Path
import json
import re
import shutil
import subprocess

work = Path('/opt/pen-mobile-build')
workspace = Path(__file__).resolve().parents[2]
source = work / 'piliplus/build/linux/arm64/release/bundle'
target = work / 'delivery/piliplus'
assert (source / 'piliplus').is_file(), 'Build must succeed before staging'
target.mkdir(parents=True, exist_ok=True)
shutil.copytree(source, target, dirs_exist_ok=True)
sysroot = work / 'sysroot'
search = [source / 'lib', sysroot / 'usr/lib/aarch64-linux-gnu', sysroot / 'lib/aarch64-linux-gnu']
library_index = {}
for folder in [sysroot / 'usr/lib', sysroot / 'lib']:
    for library in folder.rglob('*.so*'):
        if library.is_file(): library_index.setdefault(library.name, library)
helper = sysroot / 'usr/lib/aarch64-linux-gnu/webkit2gtk-4.1'
shutil.copytree(helper, target / 'webkit2gtk-4.1', dirs_exist_ok=True)
audio_plugins = sysroot / 'usr/lib/aarch64-linux-gnu/alsa-lib'
if audio_plugins.is_dir():
    (target / 'alsa-lib').mkdir(exist_ok=True)
    for plugin in audio_plugins.glob('*pulse.so'):
        shutil.copy2(plugin, target / 'alsa-lib' / plugin.name)
queue = [p for p in target.rglob('*') if p.is_file() and p.read_bytes()[:4] == b'\x7fELF']
queue.append(sysroot / 'usr/lib/aarch64-linux-gnu/libmpv.so.2')
copied = set()
while queue:
    file = queue.pop()
    if file.name in copied: continue
    copied.add(file.name)
    if not file.is_relative_to(target):
        shutil.copy2(file.resolve(), target / 'lib' / file.name)
    header = subprocess.check_output(['readelf', '-h', file], text=True)
    if 'AArch64' not in header: raise ValueError('Unexpected architecture: ' + str(file))
    dynamic = subprocess.check_output(['readelf', '-d', file], text=True)
    for name in re.findall(r'\(NEEDED\).*?\[(.*?)\]', dynamic):
        # The launcher supplies the tested private glibc, never copy a loader
        # over the firmware or replace the compositor's runtime.
        if name in copied or name in {'libc.so.6', 'ld-linux-aarch64.so.1'}: continue
        candidate = next((folder / name for folder in [target / 'lib', *search] if (folder / name).exists()), None)
        if candidate is None: candidate = library_index.get(name)
        if candidate is None: raise ValueError(f'{file}: missing {name}')
        queue.append(candidate)

icon = workspace / 'piliplus/assets/images/logo.png'
if not icon.is_file():
    icon = next((workspace / 'piliplus/assets').rglob('logo*.png'))
shutil.copy2(icon, target / 'icon.png')
for name in ['LICENSE', 'README.md']:
    shutil.copy2(workspace / 'piliplus' / name, target / name)
commit = subprocess.check_output(['git', '-C', workspace / 'piliplus', 'rev-parse', 'HEAD'], text=True).strip()
(target / 'port-source.json').write_text(json.dumps({'upstream': 'https://github.com/bggRGjQaUbCoE/PiliPlus',
    'commit': commit, 'flutter': '3.47.9', 'architecture': 'linux-arm64', 'dart_define': 'PILIPLUS_PEN=true'}, indent=2))
subprocess.run(['tar', '-czf', workspace / 'denial-port/build/piliplus-arm64.tar.gz', '-C', target.parent, target.name], check=True)
print('Staged', target, 'with', len(copied), 'ARM64 ELF dependencies')
