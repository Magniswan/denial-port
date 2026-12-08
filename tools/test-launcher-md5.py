import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile
import sys

root = Path(__file__).resolve().parents[1]
update = root / 'dist/directory-update-20261205'
with zipfile.ZipFile(root / 'build/installer-0.1.20/8001779591038452.0_1_20.amr') as archive:
    original = archive.read('manifest.json')
if len(sys.argv) > 1:
    original = Path(sys.argv[1]).read_bytes()
before, after = json.loads(original), json.loads((update / 'manifest.json').read_bytes())
assert {k: v for k, v in before.items() if k != 'cert'} == {k: v for k, v in after.items() if k != 'cert'}
changed = [name for name in before['cert'] if before['cert'][name] != after['cert'][name]]
assert changed == ['assets/install-denial.sh'], changed
data = (update / 'install-denial.sh').read_bytes()
assert after['cert'][changed[0]] == {'size': len(data), 'md5': hashlib.md5(data).hexdigest()}
with tempfile.TemporaryDirectory() as temporary:
    base = Path(temporary)
    slot = base / 'pkg/a'
    (slot / 'assets').mkdir(parents=True)
    (slot / 'manifest.json').write_bytes(original)
    (slot / 'assets/install-denial.sh').write_bytes(data)
    env = dict(os.environ, DENIAL_FALCON_PACKAGE_ROOT=str(base / 'pkg'), DENIAL_REPAIR_BACKUP_ROOT=str(base / 'backup'))
    command = ['sh', str(root / 'tools/repair-launcher-md5.sh'), str(update)]
    for _ in range(2):
        subprocess.run(command, env=env, check=True, capture_output=True)
    assert (slot / 'manifest.json').read_bytes() == (update / 'manifest.json').read_bytes()
    assert (base / 'backup/a/manifest.json').read_bytes() == original
    unknown = dict(after, unexpected_version=True)
    (slot / 'manifest.json').write_text(json.dumps(unknown))
    previous = (slot / 'manifest.json').read_bytes()
    result = subprocess.run(command, env=env, capture_output=True)
    assert result.returncode == 94
    assert (slot / 'manifest.json').read_bytes() == previous
print('Passed: exact asset MD5/size, other certificates preserved, backup, repeat repair and unknown-manifest rejection')
