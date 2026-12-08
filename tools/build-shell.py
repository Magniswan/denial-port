import json
import os
import pathlib
import re
import subprocess
import sys
import tarfile
import yaml

workspace = pathlib.Path(__file__).resolve().parents[2]
work = pathlib.Path('/opt/denial-ui-build')
flutter = work / 'flutter'
shell = pathlib.Path(os.environ.get('DENIAL_SHELL_SOURCE_ROOT', workspace / 'denial')) / 'dart_shell'
sdk = work / 'sdk/dart-sdk/bin'
lock = yaml.safe_load((shell / 'pubspec.lock').read_text())
entries = []

def add(name, path):
    manifest = yaml.safe_load((path / 'pubspec.yaml').read_text())
    language = re.search(r'(\d+)\.(\d+)', manifest.get('environment', {}).get('sdk', '2.12'))
    entries.append({'name': name, 'rootUri': path.as_uri()+'/',
                    'packageUri': 'lib/', 'languageVersion': '.'.join(language.groups())})

add('denial_dart_shell', shell)
for name, package in lock['packages'].items():
    source, desc = package['source'], package['description']
    if source == 'hosted':
        key = f"{name}-{package['version']}"
        path = work / 'pub' / key
        if not (path / 'pubspec.yaml').exists():
            with tarfile.open(workspace / 'downloads/denial-ui-pub' / f'{key}.tar.gz') as archive:
                archive.extractall(path, filter='data')
    elif source == 'path':
        path = (shell / desc['path']).resolve()
    elif source == 'sdk':
        if name == 'sky_engine':
            continue
        path = flutter / 'packages' / name
    else:
        continue  # Only the unused test-only denial_taskbar plugin is a Git dependency.
    add(name, path)

config = work / 'package_config.json'
config.write_text(json.dumps({'configVersion': 2, 'packages': entries}))
if '--config-only' in sys.argv:
    sys.exit()
subprocess.run([sdk / 'dartaotruntime', work / 'host/frontend_server_aot.dart.snapshot',
    '--sdk-root', str(work / 'cfe/flutter_patched_sdk_product') + '/',
    '--target=flutter', '--target-os=linux', '--aot', '--tfa', '--no-print-incremental-dependencies',
    '-Ddart.vm.product=true', '-Ddart.vm.profile=false', '--packages', config,
    '--output-dill', work / 'shell.dill', shell / 'lib/main.dart'], check=True, cwd=shell)

# The Android cross generator emits compressed pointers; use the matching
# native Linux ARM64 generator instead, under QEMU on this build host.
snapshot = work / 'arm/gen_snapshot'
snapshot.chmod(0o755)
qemu = workspace / 'downloads/qemu-host/usr/bin/qemu-aarch64'
system = workspace / 'denial-port/dist/runtime/system'
loader = system / 'usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1'
libs = ':'.join(str(system / path) for path in ('usr/lib/aarch64-linux-gnu', 'lib/aarch64-linux-gnu'))
subprocess.run([qemu, loader, '--library-path', libs, snapshot, '--snapshot_kind=app-aot-elf',
    '--strip', f'--elf={work}/libapp.so', work / 'shell.dill'], check=True)
output = workspace / 'denial-port/dist/denial-shell-linux-candidate.so'
output.write_bytes((work / 'libapp.so').read_bytes())
print(f'Linux ARM64 shell: {output}')
