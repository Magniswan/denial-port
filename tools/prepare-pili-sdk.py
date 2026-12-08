"""Apply PiliPlus's upstream Linux framework patches to its isolated SDK."""
from pathlib import Path
import json
import re
import subprocess
import shutil

work = Path('/opt/pen-mobile-build')
app, sdk = work / 'piliplus', work / 'flutter'
for shell in sdk.rglob('*.sh'):
    content = shell.read_bytes()
    if b'\r\n' in content:
        shell.write_bytes(content.replace(b'\r\n', b'\n'))
script = (app / 'lib/scripts/patch.ps1').read_text()
variables = dict(re.findall(r'\$(\w+)\s*=\s*"(lib/scripts/[^"\n]+)"', script))
group = re.search(r'\$patches\s*=\s*@\((.*?)\)', script, re.S).group(1)
for variable in re.findall(r'\$(\w+)', group):
    patch = app / variables[variable]
    # The cloned Windows checkout may have CRLF; git apply requires LF context.
    data = patch.read_text().replace('\r\n', '\n').encode()
    checked = subprocess.run(['git', 'apply', '--reverse', '--check', '-'], cwd=sdk, input=data, capture_output=True)
    if checked.returncode:
        subprocess.run(['git', 'apply', '-'], cwd=sdk, input=data, check=True)
    print('Framework patch:', patch.name, flush=True)

config = json.loads((app / '.dart_tool/package_config.json').read_text())
material = next(Path(p['rootUri'].removeprefix('file://')) for p in config['packages'] if p['name'] == 'material_ui')
names = ['modal_barrier_material', 'navigation_drawer', 'popup_menu', 'fab',
         'text_field', 'scaffold', 'refresh_indicator', 'tabs']
for name in names:
    patch = app / f'lib/scripts/material/{name}.patch'
    data = patch.read_text().replace('\r\n', '\n').encode()
    checked = subprocess.run(['git', 'apply', '--reverse', '--check', '-'], cwd=material, input=data, capture_output=True)
    if checked.returncode:
        subprocess.run(['git', 'apply', '-'], cwd=material, input=data, check=True)

command = sdk / 'packages/flutter_tools/lib/src/commands/build_linux.dart'
text = command.read_text()
marker = '    // TODO(fujino): https://github.com/flutter/flutter/issues/74929'
if marker in text:
    start = text.index(marker)
    end = text.index('    // Building for riscv64', start)
    command.write_text(text[:start] + '    // ARM64 is built with the isolated sysroot and matching artifacts.\n' + text[end:])
print('Configured isolated ARM64 cross build', flush=True)

# Official Linux ARM64 snapshots use the native generator. Run that exact
# generator under QEMU, avoiding Android's incompatible compressed pointers.
engine = sdk / 'bin/cache/artifacts/engine/linux-arm64-release'
common = engine.parent / 'linux-arm64'
common.mkdir(exist_ok=True)
shutil.copy2(engine.parent / 'linux-x64/icudtl.dat', common / 'icudtl.dat')
generator = engine / 'gen_snapshot'
native = engine / 'gen_snapshot.arm64'
if generator.exists() and not native.exists():
    generator.rename(native)
    native.chmod(0o755)
    generator.write_text('#!/bin/sh\nexec /mnt/d/CodexWork/pen-mobile/downloads/qemu-host/usr/bin/qemu-aarch64 '
                         '-L /opt/pen-mobile-build/sysroot ' + str(native) + ' "$@"\n')
    generator.chmod(0o755)
