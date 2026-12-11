"""Stage the Orange PipeWire runtime from verified Debian ARM64 inputs."""
import argparse
import concurrent.futures
import hashlib
import shutil
import subprocess
import tarfile
import tempfile
import urllib.request
import importlib.util
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEBIAN = 'https://deb.debian.org/debian/'
CACHE = ROOT / 'build/bluetooth-downloads'
TRIPLET = 'aarch64-linux-gnu'
PACKAGES = '''
pipewire-bin pipewire-pulse libpipewire-0.3-0 libpipewire-0.3-modules libspa-0.2-modules
libspa-0.2-bluetooth wireplumber libwireplumber-0.4-0 bluez
libasound2 libbluetooth3 libdbus-1-3 libglib2.0-0 liblua5.3-0 libsystemd0
libudev1 libsbc1 libldacbt-abr2 libldacbt-enc2 libfreeaptx0 liblc3-0 libopus0
libavahi-client3 libavahi-common3
libusb-1.0-0 libwebrtc-audio-processing1 libsndfile1 libflac12 libogg0
libvorbis0a libvorbisenc2 libmpg123-0 libmp3lame0 libpcre2-8-0 libffi8
libmount1 libblkid1 libselinux1 libcap2 libgcrypt20 libgpg-error0 liblz4-1
liblzma5 libzstd1 zlib1g libgcc-s1 libstdc++6 libssl3 libreadline8 libtinfo6
'''.split()
FDK = {
    'libfdk-aac2_2.0.2-1_arm64.deb': 'f731b4375d2e3ba6b77b881d48fd860c0898a752e520b69a79eaa98b8e64ed7d',
    'libfdk-aac-dev_2.0.2-1_arm64.deb': 'f37e945d8681cfbfeb7a9ab38abb6f52c6758586545db9539355ff2c40b5a103',
}
PW_SOURCE = ('pool/main/p/pipewire/pipewire_0.3.65.orig.tar.bz2',
             'c78c95cdff2774418f0a9468e94a1b2800761d322f13104df6501e1a0dc92558')


def fetch(item):
    path, digest = item
    local = CACHE / Path(path).name
    if not local.is_file() or hashlib.sha256(local.read_bytes()).hexdigest() != digest:
        with urllib.request.urlopen(DEBIAN + path, timeout=30) as response:
            content = response.read()
        if hashlib.sha256(content).hexdigest() != digest:
            raise ValueError(f'Unexpected checksum for {path}')
        local.write_bytes(content)
    return local


def packages():
    lock = ROOT / 'tools/bluetooth-packages.tsv'
    items = dict(line.split() for line in lock.read_text().splitlines())
    if set(PACKAGES) != {Path(name).name.split('_')[0] for name in items}:
        raise ValueError('Bluetooth package inventory mismatch')
    return items | {'pool/non-free/f/fdk-aac/' + name: digest for name, digest in FDK.items()}


def stage(out, inputs, compiler):
    with tempfile.TemporaryDirectory(prefix='denial-bluetooth-') as directory:
        work = Path(directory)
        debs = work / 'debs'
        for package in inputs:
            subprocess.run(['dpkg-deb', '-x', package, debs], check=True)
        with tarfile.open(fetch(PW_SOURCE)) as archive:
            archive.extractall(work, filter='data')
        source = work / 'pipewire-0.3.65/spa'
        spec = importlib.util.spec_from_file_location('aac_policy', ROOT / 'tools/patch-pipewire-aac.py')
        policy = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(policy)
        policy.patch(source)
        codecs = source / 'plugins/bluez5'
        libraries = debs / 'usr/lib' / TRIPLET
        plugin = libraries / 'spa-0.2/bluez5/libspa-codec-bluez5-aac.so'
        subprocess.run([compiler, '-std=gnu11', '-shared', '-fPIC', '-O2',
                        '-DCODEC_PLUGIN', '-I' + str(source / 'include'),
                        '-I' + str(debs / 'usr/include'), codecs / 'a2dp-codec-aac.c',
                        codecs / 'media-codecs.c', libraries / 'libfdk-aac.so.2',
                        '-Wl,-z,defs', '-o', plugin], check=True)
        bin_dir = out / 'bin'
        bin_dir.mkdir(parents=True)
        for name in ('pipewire', 'pw-cli', 'wireplumber', 'wpctl'):
            shutil.copy2(debs / 'usr/bin' / name, bin_dir)
        proxy = next(debs.glob('usr/**/mpris-proxy'))
        shutil.copy2(proxy, bin_dir)
        lib_dir = out / 'lib'
        lib_dir.mkdir()
        for directory in (libraries, debs / 'lib' / TRIPLET):
            for lib in sorted(directory.glob('*.so.*')):
                if lib.is_file():
                    shutil.copy2(lib, lib_dir / lib.name)
        for name in ('pipewire-0.3', 'spa-0.2', 'wireplumber-0.4'):
            shutil.copytree(libraries / name, lib_dir / name)
        for name in ('pipewire', 'wireplumber', 'spa-0.2'):
            shutil.copytree(debs / 'usr/share' / name, out / 'share' / name)
        settings = out / 'share/wireplumber/bluetooth.lua.d/90-denial.lua'
        settings.write_text(
            'bluez_monitor.properties["bluez5.codecs"] = "[ sbc sbc_xq aac ldac ]"\n'
            'bluez_monitor.properties["bluez5.enable-hw-volume"] = true\n'
            'bluez_monitor.properties["bluez5.dummy-avrcp-player"] = false\n'
            'bluez_monitor.properties["with-logind"] = false\n'
        )
        (out / 'share/wireplumber/main.lua.d/90-denial.lua').write_text(
            'alsa_monitor.enabled = false\n'
        )
        for package in PACKAGES + ['libfdk-aac2']:
            notice = debs / 'usr/share/doc' / package / 'copyright'
            if notice.is_file():
                target = out / 'licenses' / package
                target.parent.mkdir(exist_ok=True)
                shutil.copy2(notice, target)
        (out / 'sources.tsv').write_text(''.join(
            f'{digest}\t{DEBIAN}{path}\n' for path, digest in packages().items()
        ) + f'{PW_SOURCE[1]}\t{DEBIAN}{PW_SOURCE[0]}\n')
        shutil.copy2(ROOT / 'tools/patch-pipewire-aac.py', out / 'aac-policy-source.py')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--stage', type=Path)
    parser.add_argument('--compiler', default='aarch64-linux-gnu-gcc')
    args = parser.parse_args()
    CACHE.mkdir(parents=True, exist_ok=True)
    with concurrent.futures.ThreadPoolExecutor(max_workers=12) as pool:
        inputs = list(pool.map(fetch, packages().items()))
    fetch(PW_SOURCE)
    if args.stage:
        stage(args.stage, inputs, args.compiler)
