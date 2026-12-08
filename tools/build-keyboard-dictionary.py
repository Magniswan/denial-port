from collections import defaultdict
import hashlib
import json
from pathlib import Path
import re
import shutil

root = Path(__file__).resolve().parents[1]
source = root.parent / 'rime-pinyin-simp'
output = root / 'build/keyboard-polish'
output.mkdir(parents=True, exist_ok=True)
entries = defaultdict(dict)
completions = defaultdict(dict)
words = 0
for file in [source / 'pinyin_simp.dict.yaml', root / 'amr/keyboard-common.tsv']:
    for line in file.read_text(encoding='utf-8-sig').splitlines():
        fields = line.split('\t')
        if len(fields) < 2 or fields[0].startswith('#'): continue
        word, pronunciation = fields[:2]
        syllables = pronunciation.split()
        spelling = ''.join(syllables)
        if not word or not re.fullmatch('[a-z]+', spelling): continue
        weight = int(fields[2]) if len(fields) > 2 and fields[2].isdigit() else 0
        entries[spelling][word] = max(weight, entries[spelling].get(word, 0))
        for length in range(1, len(spelling)):
            prefix = spelling[:length]
            completions[prefix][word] = max(weight, completions[prefix].get(word, 0))
        if len(syllables) > 1:
            abbreviation = ''.join(s[0] for s in syllables)
            entries[abbreviation][word] = max(weight // 5, entries[abbreviation].get(word, 0))
        words += 1
with (output / 'pinyin.tsv').open('w', encoding='utf-8', newline='\n') as dest:
    for key, values in sorted(entries.items()):
        ranked = sorted(values, key=lambda word: (-values[word], word))
        # Retain the full set of individual characters, alongside common phrases.
        chosen = list(dict.fromkeys([*ranked[:64], *(w for w in ranked if len(w) == 1)]))
        dest.write('\t'.join([key, *chosen]) + '\n')
with (output / 'pinyin-completions.tsv').open('w', encoding='utf-8', newline='\n') as dest:
    for key, values in sorted(completions.items()):
        ranked = sorted(values, key=lambda word: (-values[word], word))[:8]
        dest.write('\t'.join([key, *ranked]) + '\n')
shutil.copy2(source / 'LICENSE', output / 'pinyin-LICENSE.txt')
shutil.copy2(source / 'AUTHORS', output / 'pinyin-AUTHORS.txt')
info = {'source': 'rime-pinyin-simp/pinyin_simp.dict.yaml',
        'sourceSha256': hashlib.sha256((source / 'pinyin_simp.dict.yaml').read_bytes()).hexdigest(),
        'inputEntries': words, 'spellingKeys': len(entries),
        'completionKeys': len(completions),
        'completionSha256': hashlib.sha256((output / 'pinyin-completions.tsv').read_bytes()).hexdigest(),
        'sha256': hashlib.sha256((output / 'pinyin.tsv').read_bytes()).hexdigest()}
(output / 'pinyin-source.json').write_text(json.dumps(info, indent=2) + '\n', encoding='utf-8', newline='\n')
print(json.dumps(info))
