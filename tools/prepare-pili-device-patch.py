from pathlib import Path
import shutil
import subprocess

workspace = Path(__file__).resolve().parents[2]
work = Path('/opt/pen-mobile-build')
out = workspace / 'denial-port/build/pili-device-patch'
out.mkdir(exist_ok=True)
bundle = work / 'piliplus/build/linux/arm64/release/bundle'
shutil.copy2(bundle / 'piliplus', out / 'piliplus')
shutil.copy2(bundle / 'lib/libapp.so', out / 'libapp.so')
for plugin in (work / 'sysroot/usr/lib/aarch64-linux-gnu/alsa-lib').glob('*pulse.so'):
    shutil.copy2(plugin, out / plugin.name)
rk = work / 'rkmpp/install/lib'
if (rk / 'libavcodec.so.59').exists():
    for name in ['libavcodec.so.59', 'libavutil.so.57']:
        shutil.copy2(rk / name, out / name)
    shutil.copy2(work / 'sysroot/usr/lib/aarch64-linux-gnu/librockchip_mpp.so.1', out / 'librockchip_mpp.so.1')
for file in out.iterdir():
    header = subprocess.check_output(['readelf', '-h', file], text=True)
    assert 'AArch64' in header, file
    print(file.name, file.stat().st_size, 'ARM64')
