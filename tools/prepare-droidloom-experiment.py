"""Prepare isolated host-side sources and official binaries, never install firmware."""
from pathlib import Path
import ctypes
import ctypes.util
import hashlib
import io
import json
import tarfile

root = Path(__file__).resolve().parents[1]
work = Path.home() / '.cache/pen-mobile/droidloom-experiment'
work.mkdir(parents=True, exist_ok=True)
downloads = root.parent / 'downloads'
packages = {
    'droidloom-runtime-0.1.0-63-aarch64.pkg.tar.zst': '7b44f508d09e0891470708a33038091bb64ada2c9ec8f53beab9289ac45abdf1',
    'droidloom-source-0.1.0-63.tar.gz': 'f31ef2e05797abbd4bb4b2e0ba1dfadd006238048971392da6e201e95e697978',
}
inventory = {}
for name, digest in packages.items():
    path = downloads / 'droidloom' / name
    data = path.read_bytes()
    assert hashlib.sha256(data).hexdigest() == digest, name
    inventory[name] = digest
    dest = work / ('runtime' if name.endswith('.zst') else 'source')
    if not (dest / '.extracted').exists():
        dest.mkdir(exist_ok=True)
        if name.endswith('.zst'):
            lib = ctypes.CDLL(ctypes.util.find_library('zstd'))
            class Buffer(ctypes.Structure):
                _fields_ = [('data', ctypes.c_void_p), ('size', ctypes.c_size_t), ('pos', ctypes.c_size_t)]
            lib.ZSTD_createDStream.restype = ctypes.c_void_p
            lib.ZSTD_initDStream.argtypes = [ctypes.c_void_p]
            lib.ZSTD_freeDStream.argtypes = [ctypes.c_void_p]
            lib.ZSTD_decompressStream.argtypes = [ctypes.c_void_p, ctypes.POINTER(Buffer), ctypes.POINTER(Buffer)]
            lib.ZSTD_decompressStream.restype = ctypes.c_size_t
            lib.ZSTD_isError.argtypes = [ctypes.c_size_t]
            stream = lib.ZSTD_createDStream()
            lib.ZSTD_initDStream(stream)
            compressed = ctypes.create_string_buffer(data)
            incoming = Buffer(ctypes.addressof(compressed), len(data), 0)
            decoded = io.BytesIO()
            try:
                while True:
                    chunk = ctypes.create_string_buffer(131072)
                    outgoing = Buffer(ctypes.addressof(chunk), len(chunk), 0)
                    result = lib.ZSTD_decompressStream(stream, ctypes.byref(outgoing), ctypes.byref(incoming))
                    assert not lib.ZSTD_isError(result), result
                    decoded.write(chunk.raw[:outgoing.pos])
                    assert decoded.tell() < 256 * 1024 * 1024
                    if result == 0 and incoming.pos == incoming.size: break
                    assert outgoing.pos or incoming.pos < incoming.size, 'Truncated zstd frame'
            finally:
                lib.ZSTD_freeDStream(stream)
            decoded.seek(0)
            archive = tarfile.open(fileobj=decoded)
        else:
            archive = tarfile.open(path)
        with archive:
            archive.extractall(dest, filter='data')
        (dest / '.extracted').touch()
        print('EXTRACTED', dest, flush=True)
kernel = downloads / 'kernel-rk3562-5694166.tar.gz'
inventory[kernel.name] = hashlib.sha256(kernel.read_bytes()).hexdigest()
source = work / 'kernel_rk3562-5694166b64e754c4f5004b114a30ef208aa76a06'
if not (source / '.extracted').exists():
    with tarfile.open(kernel) as archive:
        archive.extractall(work, filter='data')
    (source / '.extracted').touch()
    print('EXTRACTED', source, flush=True)
(root / 'build/droidloom-source-inventory.json').write_text(json.dumps(inventory, indent=2) + '\n')
print('READY', work)
