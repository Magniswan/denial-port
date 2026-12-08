from pathlib import Path
import hashlib
import json
import subprocess

root = Path(__file__).resolve().parents[1]
patch = root / 'dist/directory-update-20261205'
count = 0
for line in (patch / 'SHA256SUMS').read_text().splitlines():
    digest, name = line.split(maxsplit=1)
    file = patch / name
    assert file.resolve().is_relative_to(patch.resolve())
    data = file.read_bytes()
    assert hashlib.sha256(data).hexdigest() == digest, name
    if name.endswith('.sh'):
        assert b'\r\n' not in data, name
        subprocess.run(['sh', '-n', file], check=True)
    if name in {'piliplus', 'pili-rkmpp-probe', 'libapp.so', 'denial-shell-aot.so'} or name.endswith('_pulse.so') or '.so.' in name:
        assert data[:6] == b'\x7fELF\x02\x01' and int.from_bytes(data[18:20], 'little') == 183, name
    count += 1
manifest = json.loads((patch / 'manifest.json').read_bytes())
installer = (patch / 'install-denial.sh').read_bytes()
assert manifest['cert']['assets/install-denial.sh'] == {'size': len(installer), 'md5': hashlib.md5(installer).hexdigest()}
info = json.loads((patch / 'shell-input-build.json').read_bytes())
assert hashlib.sha256((patch / 'denial-shell-aot.so').read_bytes()).hexdigest() == info['binarySha256']
print(f'Validated {count} directory-update files: hashes, POSIX scripts, ARM64 components and launcher MD5/size')
