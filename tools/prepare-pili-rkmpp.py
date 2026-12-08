from pathlib import Path
import hashlib
import tarfile
import urllib.request

work = Path('/opt/pen-mobile-build/rkmpp')
work.mkdir(parents=True, exist_ok=True)
sources = {
    'ffmpeg-5.1.8.tar.xz': 'https://ffmpeg.org/releases/ffmpeg-5.1.8.tar.xz',
    'mpp.tar.gz': 'https://codeload.github.com/nyanmisaka/mpp/tar.gz/refs/heads/jellyfin-mpp',
    'mpv-vd-lavc.c': 'https://raw.githubusercontent.com/mpv-player/mpv/v0.35.1/video/decode/vd_lavc.c',
}
for name, url in sources.items():
    dest = work / name
    if not dest.exists():
        with urllib.request.urlopen(url, timeout=60) as response:
            data = response.read()
        dest.write_bytes(data)
    print(name, dest.stat().st_size, hashlib.sha256(dest.read_bytes()).hexdigest(), flush=True)
    if name.endswith(('.xz', '.gz')):
        with tarfile.open(dest) as archive:
            archive.extractall(work, filter='data')
