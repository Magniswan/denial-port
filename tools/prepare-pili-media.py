from pathlib import Path
import hashlib
import shutil
import json
import sys

root = Path(__file__).resolve().parents[1]
output = root / 'dist/pili-media-20261205'
output.mkdir(parents=True, exist_ok=True)
for name in ['libavcodec.so.59', 'libavutil.so.57', 'librockchip_mpp.so.1']:
    shutil.copy2(root / 'build/pili-device-patch' / name, output / name)
for name in ['pili-rkmpp-probe', 'pili-mpv-probe']:
    shutil.copy2(root / 'build' / name, output / name)
shutil.copy2(root.parent / '../flutter-rk3562/source/WPE4YDPv2/assets/wpe-runtime/tests/mpp-smoke.mp4', output / 'mpp-smoke.mp4')
shutil.copy2(root / 'tools/check-pili-media-device.sh', output / 'check-pili-media-device.sh')
if '--with-app' in sys.argv:
    binary = root / 'build/pili-device-patch/libapp.so'
    sources = {}
    for name in ['lib/utils/storage_pref.dart', 'lib/plugin/pl_player/controller.dart', 'lib/utils/pen_system_volume.dart']:
        file = root.parent / 'piliplus' / name
        assert binary.stat().st_mtime >= file.stat().st_mtime, 'Build the current application first'
        sources[name] = hashlib.sha256(file.read_bytes()).hexdigest()
    shutil.copy2(binary, output / 'libapp.so')
    shutil.copy2(root / 'amr/desktop-app.sh', output / 'desktop-app.sh')
    for name in ['audio-runtime.sh', 'desktop-runtime.sh', 'pen-system-volume.sh', 'pen-speaker-volume.tsv']:
        shutil.copy2(root / 'amr' / name, output / name)
    compositor = root / 'dist/deniald-panel-candidate'
    for name in ['audio.rs', 'pen_volume.rs']:
        file = root.parent / 'denial/compositor/src/bin/deniald/system_controls' / name
        assert compositor.stat().st_mtime >= file.stat().st_mtime, 'Build the current compositor first'
        sources['compositor/' + name] = hashlib.sha256(file.read_bytes()).hexdigest()
    shutil.copy2(compositor, output / 'deniald')
    shutil.copy2(root / 'amr/run-denial.sh', output / 'run-denial.sh')
    shutil.copy2(root / 'tools/apply-pili-media.sh', output / 'apply-pili-media.sh')
    (output / 'pili-media-build.json').write_text(json.dumps({
        'binarySha256': hashlib.sha256(binary.read_bytes()).hexdigest(),
        'compositorSha256': hashlib.sha256(compositor.read_bytes()).hexdigest(),
        'sources': sources, 'ffmpeg': '5.1.8', 'mppFirmwareRevision': '7d6c3974',
        'decoder': 'rkmpp-copy', 'defaultQuality': 64,
        'features': ['rkmpp-backpressure', 'bounded-decode-threads', 'pen-codec-defaults', 'codec-diagnostics', 'native-system-volume']
    }, indent=2) + '\n', encoding='utf-8', newline='\n')
(output / 'SHA256SUMS').write_text(''.join(
    f'{hashlib.sha256(file.read_bytes()).hexdigest()}  {file.name}\n'
    for file in sorted(output.iterdir()) if file.is_file() and file.name != 'SHA256SUMS'), encoding='utf-8', newline='\n')
print(output)
