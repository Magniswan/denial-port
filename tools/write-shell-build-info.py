from pathlib import Path
import hashlib
import json
import re

workspace = Path(__file__).resolve().parents[2]
root = workspace / 'denial-port'
binary = root / 'dist/denial-shell-linux-candidate.so'
assert binary.stat().st_mtime >= Path('/opt/denial-ui-build/shell.dill').stat().st_mtime
data = binary.read_bytes()
assert data[:6] == b'\x7fELF\x02\x01' and int.from_bytes(data[18:20], 'little') == 183
features = re.findall(rb'product[^\0]{0,240}arm64[^\0]{0,80}', data)
assert any(b' linux no-compressed-pointers' in item for item in features)
source = Path('/opt/pen-mobile-build/denial')
digest = hashlib.sha256()
files = []
for component in ['dart_shell/lib', 'plugins/denial_desktop/lib', 'packages/denial_flutter_sdk/lib']:
    for file in sorted((source / component).rglob('*.dart')):
        relative = file.relative_to(source).as_posix()
        checksum = hashlib.sha256(file.read_bytes()).hexdigest()
        assert hashlib.sha256((workspace / 'denial' / relative).read_bytes()).hexdigest() == checksum, relative
        digest.update(f'{relative}:{checksum}\n'.encode())
        files.append({'path': relative, 'sha256': checksum})
info = {'binarySha256': hashlib.sha256(data).hexdigest(), 'architecture': 'linux-arm64',
        'sourceTreeSha256': digest.hexdigest(), 'sourceFiles': files,
        'features': ['narrow-portrait-shade', 'quick-tile-long-press', 'on-demand-keyboard', 'floating-landscape-keyboard',
                     'native-key-proportions', 'scrollable-expanded-pinyin-candidates', 'pinyin-user-dictionary']}
(root / 'build/shell-input-build.json').write_text(json.dumps(info, indent=2), encoding='utf-8')
print('Verified Linux ARM64 shell and matching source tree:', info['binarySha256'])
