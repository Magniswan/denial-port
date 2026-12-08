from pathlib import Path
import json

root = Path(__file__).resolve().parents[1]
manifest = json.loads((root / 'build/pili-original-FontManifest.json').read_bytes())
family = 'Roboto'
# The stock Linux engine has no usable default font on this Buildroot image.
# Register an application font, independently of Fontconfig's discovery.
manifest = [entry for entry in manifest if entry['family'] != family]
manifest.append({'family': family, 'fonts': [{'asset': 'fonts/PenSansCJK.otf'}]})
(root / 'build/pili-FontManifest.json').write_text(
    json.dumps(manifest, ensure_ascii=False) + '\n', encoding='utf-8', newline='\n')
