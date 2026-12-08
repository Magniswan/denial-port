from pathlib import Path
import hashlib
import json
import shutil

root = Path(__file__).resolve().parents[1]
source = root / 'build/keyboard-polish'
output = root / 'dist/keyboard-polish-20261205'
output.mkdir(parents=True, exist_ok=True)
info = json.loads((source / 'shell-input-build.json').read_bytes())
assert hashlib.sha256((source / 'denial-shell-aot.so').read_bytes()).hexdigest() == info['binarySha256']
for item in info['sourceFiles']:
    assert hashlib.sha256((root.parent / 'denial' / item['path']).read_bytes()).hexdigest() == item['sha256'], item['path']
dictionary = json.loads((source / 'pinyin-source.json').read_bytes())
assert hashlib.sha256((source / 'pinyin.tsv').read_bytes()).hexdigest() == dictionary['sha256']
assert hashlib.sha256((source / 'pinyin-completions.tsv').read_bytes()).hexdigest() == dictionary['completionSha256']
for name in ['denial-shell-aot.so', 'shell-input-build.json', 'pinyin.tsv', 'pinyin-completions.tsv', 'pinyin-LICENSE.txt', 'pinyin-AUTHORS.txt', 'pinyin-source.json']:
    shutil.copy2(source / name, output / name)
for name in ['MaterialIcons-Regular.otf', 'MaterialIcons_LICENSE.txt']:
    shutil.copy2(root / 'build' / name, output / name)
shutil.copy2(root / 'tools/apply-keyboard-polish.sh', output / 'apply-keyboard-polish.sh')
shutil.copy2(root / 'amr/desktop-runtime.sh', output / 'desktop-runtime.sh')
(output / 'SHA256SUMS').write_text(''.join(
    f'{hashlib.sha256(file.read_bytes()).hexdigest()}  {file.name}\n'
    for file in sorted(output.iterdir()) if file.is_file() and file.name != 'SHA256SUMS'), encoding='utf-8', newline='\n')
print('Prepared keyboard-only directory update:', output)
