"""Prepare a directory-only repair from the exact installed 0.1.20 launcher."""
from pathlib import Path
import hashlib
import json
import shutil
import zipfile
import sys

root = Path(__file__).resolve().parents[1]
output = root / 'dist/directory-update-20261205'
output.mkdir(parents=True, exist_ok=True)
md5 = lambda data: hashlib.md5(data).hexdigest()
with zipfile.ZipFile(root / 'build/installer-0.1.20/8001779591038452.0_1_20.amr') as archive:
    original = archive.read('manifest.json')
if '--installed-manifest' in sys.argv:
    installed = Path(sys.argv[sys.argv.index('--installed-manifest') + 1]).read_bytes()
    packaged_data, installed_data = json.loads(original), json.loads(installed)
    # Falcon adds platform desktop visibility to the installed manifest.
    # Preserve it, while refusing any unrelated package or certificate changes.
    installed_without_props = dict(installed_data)
    installed_without_props.pop('props', None)
    packaged_without_props = dict(packaged_data)
    packaged_without_props.pop('props', None)
    assert installed_without_props == packaged_without_props, 'Installed package differs beyond Falcon desktop properties'
    original = installed
manifest = json.loads(original)
assert manifest['appid'] == '8001779591038452' and manifest['version'] == '0.1.20'
installer = (root / 'amr/install-denial.sh').read_bytes()
manifest['cert']['assets/install-denial.sh'] = {'size': len(installer), 'md5': md5(installer)}
repaired = (json.dumps(manifest, ensure_ascii=False, indent=2) + '\n').encode()
(output / 'manifest.json').write_bytes(repaired)
(output / 'install-denial.sh').write_bytes(installer)
(output / 'launcher-checks.conf').write_text(
    f'original_manifest_md5={md5(original)}\nrepaired_manifest_md5={md5(repaired)}\ninstaller_md5={md5(installer)}\n', encoding='utf-8', newline='\n')
for name in ['apply-directory-update.sh', 'apply-pili-device-patch.sh', 'repair-launcher-md5.sh', 'start-piliplus-on-device.sh']:
    shutil.copy2(root / 'tools' / name, output / name)
shutil.copy2(root / 'amr/desktop-app.sh', output / 'desktop-app.sh')
shutil.copy2(root / 'amr/piliplus-xdg-user-dir.sh', output / 'piliplus-xdg-user-dir.sh')
if (root / 'build/pili-FontManifest.json').exists():
    shutil.copy2(root / 'build/pili-FontManifest.json', output / 'pili-FontManifest.json')
shutil.copy2(root / 'amr/audio-runtime.sh', output / 'audio-runtime.sh')
if (root / 'build/pili-rkmpp-probe').exists():
    shutil.copy2(root / 'build/pili-rkmpp-probe', output / 'pili-rkmpp-probe')
    shutil.copy2(root.parent / '../flutter-rk3562/source/WPE4YDPv2/assets/wpe-runtime/tests/mpp-smoke.mp4', output / 'mpp-smoke.mp4')
for file in (root / 'build/pili-device-patch').iterdir():
    if file.is_file(): shutil.copy2(file, output / file.name)
if '--with-shell' in sys.argv:
    snapshot = root / 'dist/denial-shell-linux-candidate.so'
    info_file = root / 'build/shell-input-build.json'
    info = json.loads(info_file.read_text(encoding='utf-8'))
    assert hashlib.sha256(snapshot.read_bytes()).hexdigest() == info['binarySha256']
    shutil.copy2(snapshot, output / 'denial-shell-aot.so')
    shutil.copy2(info_file, output / 'shell-input-build.json')
    shutil.copy2(root / 'amr/run-denial.sh', output / 'run-denial.sh')
    shutil.copy2(root / 'build/MaterialIcons-Regular.otf', output / 'MaterialIcons-Regular.otf')
    shutil.copy2(root / 'build/MaterialIcons_LICENSE.txt', output / 'MaterialIcons_LICENSE.txt')
(output / 'SHA256SUMS').write_text(''.join(
    f'{hashlib.sha256(file.read_bytes()).hexdigest()}  {file.name}\n'
    for file in sorted(output.iterdir()) if file.is_file() and file.name != 'SHA256SUMS'), encoding='utf-8', newline='\n')
print('Prepared directory-only update:', output)
print('Installer certificate:', manifest['cert']['assets/install-denial.sh'])
