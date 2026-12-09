"""Stage verified upstream Debian ARM64 binaries without installing system packages."""
import argparse
import hashlib
import shutil
import subprocess
import tempfile
import urllib.request
from pathlib import Path

root = Path(__file__).resolve().parents[1]
cache = root.parent / 'downloads/upower-arm64'
dist = root / 'dist'
packages = [
    ('upower', 'ba4b8d9f67b6ce8440317c24d4320664c4e004ab8996949ebb3717f20d41dde5'),
    ('libupower-glib3', '0057f330a046fc3efb793a24058ef57779241b3ef97d691624eb1d76e640556a'),
]
compiler = root.parent.parent / 'flutter-rk3562/tools/aarch64--glibc--stable-2018.11-1/bin/aarch64-buildroot-linux-gnu-gcc'
debian = 'https://deb.debian.org/debian/pool/main/u/upower/'
sources = {
    'upower_0.99.20.orig.tar.bz2': '6b11baeb4e9273def260ca86f2ed482ab4e56e8f4e999b2632d6ba0ea2bccd9a',
    'upower_0.99.20-2.debian.tar.xz': 'e8be8781185b8e9a9c5d03ea1185330ff05de81a176c6bca6737c91d7dca9135',
}


def download(filename, digest):
    cache.mkdir(parents=True, exist_ok=True)
    path = cache / filename
    if not path.exists() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        with urllib.request.urlopen(debian + filename, timeout=60) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != digest:
            raise ValueError('Package checksum mismatch: ' + filename)
        path.write_bytes(data)
    return path


def prepare(out):
    out.mkdir(parents=True, exist_ok=True)
    inventory = []
    for name, digest in packages:
        filename = f'{name}_0.99.20-2_arm64.deb'
        path = download(filename, digest)
        subprocess.run(['dpkg-deb', '-x', path, out], check=True)
        inventory.append(f'{name}\t0.99.20-2\t{digest}\t{filename}\n')
    (out / 'inventory.tsv').write_text(''.join(inventory), encoding='utf-8')
    source = root / 'tools/upower-kernel-events.c'
    subprocess.run([compiler, '-shared', '-fPIC', '-O2', '-Wall', '-Wextra', '-Werror',
                    source, '-ldl', '-o', out / 'libpen-upower-uevent.so'], check=True)
    shutil.copyfile(source, out / source.name)


def package_sources(out):
    out.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='denial-upower-source-') as temp:
        stage = Path(temp)
        for filename, digest in sources.items():
            shutil.copyfile(download(filename, digest), stage / filename)
        for name in ('prepare-upower.py', 'upower-kernel-events.c', 'upower-service.sh'):
            shutil.copyfile(root / 'tools' / name, stage / name)
        shutil.copyfile(root / 'LICENSE', stage / 'LICENSE')
        subprocess.run(['tar', '--sort=name', '--mtime=@0', '--owner=0', '--group=0',
                        '-czf', out.resolve() / 'upower-0.99.20-2-source.tar.gz', '-C', stage, '.'], check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--stage', type=Path, help='Stage into a new services directory for the online program part')
    parser.add_argument('--sources', type=Path, help='Write the corresponding source archive to this directory')
    args = parser.parse_args()
    service = root / 'tools/upower-service.sh'
    if args.stage:
        args.stage.mkdir(parents=True)
        prepare(args.stage / 'upower-0.99.20')
        launcher = args.stage / service.name
        shutil.copyfile(service, launcher)
        launcher.chmod(0o755)
    elif not args.sources:
        out = dist / 'upower-arm64'
        prepare(out)
        shutil.copyfile(service, out / service.name)
        archive = dist / 'upower-arm64.tar'
        subprocess.run(['tar', '-cf', archive, '-C', out, '.'], check=True)
        patch = dist / 'upower-update'
        patch.mkdir(exist_ok=True)
        for source in (archive, root / 'amr/run-denial.sh', root / 'tools/apply-upower.sh'):
            shutil.copyfile(source, patch / source.name)
        (patch / 'SHA256SUMS').write_text(''.join(
            f'{hashlib.sha256((patch / name).read_bytes()).hexdigest()}  {name}\n'
            for name in ['upower-arm64.tar', 'run-denial.sh', 'apply-upower.sh']
        ), encoding='utf-8')
        print(out)
    if args.sources:
        package_sources(args.sources)
