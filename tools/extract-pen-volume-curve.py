"""Extract the verified Orange HAL speaker curve; never guess another firmware ABI."""
import hashlib
import struct
from pathlib import Path

root = Path(__file__).resolve().parents[1]
data = (root / 'build/libydhal_devices.so').read_bytes()
assert hashlib.sha256(data).hexdigest() == '4e7474b427426702ce93fa5bac1e231264a0bac9a05bc7494c206a78d8d192c4'
assert data[:6] == b'\x7fELF\x02\x01'
offset = struct.unpack_from('<Q', data, 32)[0]
size, count = struct.unpack_from('<HH', data, 54)
# The firmware speaker setter indexes this table with its validated 0..100 level.
address = 0x4f430
for index in range(count):
    kind, _, start, virtual, _, length, _, _ = struct.unpack_from('<IIQQQQQQ', data, offset + index * size)
    if kind == 1 and virtual <= address and address + 404 <= virtual + length:
        values = struct.unpack_from('<101I', data, start + address - virtual)
        assert values[0] == 0 and values[-1] <= 255
        assert all(a <= b for a, b in zip(values, values[1:]))
        (root / 'amr/pen-speaker-volume.tsv').write_text(
            ''.join(f'{level} {raw}\n' for level, raw in enumerate(values)), encoding='utf-8', newline='\n')
        print('Verified firmware speaker curve: 101 levels')
        break
else:
    raise ValueError('Speaker table is outside the verified firmware segments')
