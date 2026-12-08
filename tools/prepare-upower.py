"""Stage verified upstream Debian ARM64 binaries without installing system packages."""
from pathlib import Path
import hashlib
import subprocess
import shutil
import urllib.request

root = Path(__file__).resolve().parents[1]
cache = root.parent / 'downloads/upower-arm64'
out = root / 'dist/upower-arm64'
packages = [
    ('upower', 'ba4b8d9f67b6ce8440317c24d4320664c4e004ab8996949ebb3717f20d41dde5'),
    ('libupower-glib3', '0057f330a046fc3efb793a24058ef57779241b3ef97d691624eb1d76e640556a'),
]
cache.mkdir(parents=True, exist_ok=True)
out.mkdir(parents=True, exist_ok=True)
inventory = []
for name, digest in packages:
    filename = f'{name}_0.99.20-2_arm64.deb'
    path = cache / filename
    if not path.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        with urllib.request.urlopen('https://deb.debian.org/debian/pool/main/u/upower/' + filename, timeout=60) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError('Package checksum mismatch: ' + filename)
        path.write_bytes(data)
    subprocess.run(['dpkg-deb', '-x', str(path), str(out)], check=True)
    inventory.append(f'{name}\t0.99.20-2\t{digest}\t{filename}\n')
(out / 'inventory.tsv').write_text(''.join(inventory), encoding='utf-8')
compiler = root.parent.parent / 'flutter-rk3562/tools/aarch64--glibc--stable-2018.11-1/bin/aarch64-buildroot-linux-gnu-gcc'
subprocess.run([str(compiler), '-shared', '-fPIC', '-O2', '-Wall', '-Wextra', '-Werror',
                str(root / 'tools/upower-kernel-events.c'), '-ldl', '-o',
                str(out / 'libpen-upower-uevent.so')], check=True)
shutil.copyfile(root / 'tools/upower-kernel-events.c', out / 'upower-kernel-events.c')
shutil.copyfile(root / 'tools/upower-service.sh', out / 'upower-service.sh')
subprocess.run(['tar', '-cf', str(out.with_suffix('.tar')), '-C', str(out), '.'], check=True)
patch = root / 'dist/upower-update'
patch.mkdir(exist_ok=True)
shutil.copyfile(out.with_suffix('.tar'), patch / 'upower-arm64.tar')
shutil.copyfile(root / 'amr/run-denial.sh', patch / 'run-denial.sh')
shutil.copyfile(root / 'tools/apply-upower.sh', patch / 'apply-upower.sh')
(patch / 'SHA256SUMS').write_text(''.join(
    f'{hashlib.sha256((patch / name).read_bytes()).hexdigest()}  {name}\n'
    for name in ['upower-arm64.tar', 'run-denial.sh', 'apply-upower.sh']
), encoding='utf-8')
print(out)
