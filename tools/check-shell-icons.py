"""Verify font cmap entries without rendering or inspecting screenshots."""
from pathlib import Path
import re
import struct

root = Path(__file__).resolve().parents[1]
sdk = Path('/opt/denial-ui-build/flutter')
other = Path('/opt/pen-mobile-build/flutter')
assert (sdk / 'bin/internal/material_fonts.version').read_text().strip() == (other / 'bin/internal/material_fonts.version').read_text().strip()
icons = (sdk / 'packages/flutter/lib/src/material/icons.dart').read_text()

def has_glyph(path, code):
    data = path.read_bytes()
    u16 = lambda offset: struct.unpack_from('>H', data, offset)[0]
    u32 = lambda offset: struct.unpack_from('>I', data, offset)[0]
    tables = {data[p:p+4]: u32(p+8) for p in range(12, 12+16*u16(4), 16)}
    cmap = tables[b'cmap']
    for record in range(cmap+4, cmap+4+8*u16(cmap+2), 8):
        sub = cmap + u32(record+4)
        if u16(sub) == 12:
            for group in range(sub+16, sub+16+12*u32(sub+12), 12):
                start, end, glyph = struct.unpack_from('>III', data, group)
                if start <= code <= end and glyph + code - start: return True
        if u16(sub) == 4 and code <= 0xffff:
            count = u16(sub+6)//2
            for index in range(count):
                end = u16(sub+14+2*index)
                start = u16(sub+16+2*count+2*index)
                if not start <= code <= end: continue
                delta = u16(sub+16+4*count+2*index)
                location = sub+16+6*count+2*index
                span = u16(location)
                glyph = (code+delta)&0xffff if not span else u16(location+span+2*(code-start))
                if glyph: return True
    return False

full = root / 'build/MaterialIcons-Regular.otf'
previous = root / 'dist/runtime/denial/usr/lib/denial/flutter/data/flutter_assets/fonts/MaterialIcons-Regular.otf'
for name in ['drag_handle_rounded', 'keyboard_hide_rounded', 'expand_more_rounded', 'expand_less_rounded', 'terminal_rounded']:
    code = int(re.search(rf'\b{name}\s*=\s*IconData\(0x([0-9a-fA-F]+)', icons).group(1), 16)
    assert has_glyph(full, code), name
    print(f'{name}: new font OK; old subset={has_glyph(previous, code)}')
