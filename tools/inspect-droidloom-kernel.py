"""Read-only inventory of cached kernel materials and the device FIT backup."""
from pathlib import Path
import json
import struct
import sys

if '--experiment' in sys.argv:
    experiment = Path.home() / '.cache/pen-mobile/droidloom-experiment'
    for path in experiment.joinpath('source').rglob('*.rs'):
        if 'doctor' not in str(path): continue
        print('DOCTOR_SOURCE', path)
        lines = path.read_text().splitlines()
        for i, line in enumerate(lines):
            if any(term in line for term in ['fn main', 'fn usage', 'Usage:', 'CONFIG_', 'CLONE_NEW', 'binder', 'kernel', 'env::args', 'create_dir', 'Command::new']):
                print(i + 1, line[:200])
    source = experiment / 'kernel_rk3562-5694166b64e754c4f5004b114a30ef208aa76a06'
    targets = ['hynitron,hyn_ts', 'gs_mir3da', 'hynetek,husb320', 'rk3562-orange-v10']
    hits = {term: [] for term in targets}
    for directory in [source / 'drivers', source / 'arch/arm64/boot/dts/rockchip']:
        for path in directory.rglob('*'):
            if path.suffix not in ['.c', '.h', '.dts', '.dtsi']: continue
            content = path.read_text(errors='replace')
            for term in targets:
                if term in content: hits[term].append(str(path.relative_to(source)))
    print('BOARD_DRIVER_MATCHES', json.dumps(hits, indent=2))
    root = Path(__file__).resolve().parents[1]
    (root / 'build/droidloom-board-driver-audit.json').write_text(json.dumps(hits, indent=2) + '\n')
    raise SystemExit

root = Path(__file__).resolve().parents[1]
if Path('/home/sunho').is_dir():
    for path in sorted(Path('/home/sunho').glob('linux-5.10.160*')):
        print('CACHE', path)
        for filename in ['Makefile', '.config', 'Module.symvers', 'vmlinux', '.git/config']:
            file = path / filename
            if file.is_file():
                print(filename, file.stat().st_size)
                if filename in ['Makefile', '.git/config']:
                    print('\n'.join(file.read_text(errors='replace').splitlines()[:9]))
        for file in path.glob('**/.config'):
            print('CONFIG',file)
            for line in file.read_text(errors='replace').splitlines():
                if any(key in line for key in ['CONFIG_LOCALVERSION', 'CONFIG_ANDROID', 'CONFIG_NAMESPACES', 'CONFIG_PID_NS', 'CONFIG_NET_NS', 'CONFIG_IPC_NS', 'CONFIG_CGROUPS', 'CONFIG_MODVERSIONS']):
                    print(line)
    raise SystemExit

data = (root / 'build/droidloom-boot_b.img').read_bytes()
magic, total, structure, strings, *_ = struct.unpack_from('>10I', data)
assert magic == 0xd00dfeed
pos = structure
stack = []
nodes = {}
while True:
    token, = struct.unpack_from('>I', data, pos)
    pos += 4
    if token == 1:
        end = data.index(b'\0', pos)
        stack.append(data[pos:end].decode())
        pos = (end + 4) & ~3
    elif token == 2:
        stack.pop()
    elif token == 3:
        size, nameoffset = struct.unpack_from('>II', data, pos)
        pos += 8
        nameend = data.index(b'\0', strings + nameoffset)
        name = data[strings + nameoffset:nameend].decode()
        value = data[pos:pos + size]
        nodes.setdefault('/'.join(stack), {})[name] = value
        pos = (pos + size + 3) & ~3
    elif token == 4:
        continue
    elif token == 9:
        break
    else:
        raise ValueError((token, pos))
for path, props in nodes.items():
    printable = {k: v.hex() if k in ['data', 'value'] else repr(v) for k, v in props.items()}
    print(path, printable)
    if path.startswith('/images/') and ('data-position' in props or 'data-offset' in props):
        start = int.from_bytes(props.get('data-position', b''), 'big') if 'data-position' in props else total + int.from_bytes(props['data-offset'], 'big')
        size = int.from_bytes(props['data-size'], 'big')
        payload = data[start:start + size]
        out = root / 'build' / ('droidloom-fit-' + path.rsplit('/', 1)[-1] + '.bin')
        out.write_bytes(payload)
        print('EXTRACTED', out, start, size)
