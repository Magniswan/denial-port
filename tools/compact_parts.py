"""Migrate old gzip bases without changing their extracted shared-link targets."""
import gzip
import hashlib
import io
from pathlib import Path
import tarfile
import tempfile
from device_parts import UNUSED_VULKAN
from part_archive import sha, deduplicate, shareable


def compact(folder, part):
    name = part["name"]
    src = folder / (part["hash"] + ".tar.gz")
    if sha(src) != part["hash"]:
        raise ValueError("Corrupt input: " + name)
    tmp = folder / (name + ".new")
    seen = {}
    excluded = {"tree/" + path for path in UNUSED_VULKAN} if name == "desktop" else set()
    with tarfile.open(src, "r|gz") as inp, tmp.open("wb") as f, \
            gzip.GzipFile(filename="", fileobj=f, mode="wb", mtime=0, compresslevel=6) as gz, \
            tarfile.open(fileobj=gz, mode="w|") as out:
        for member in inp:
            if member.name in excluded:
                continue
            if member.islnk() and member.linkname in excluded:
                raise ValueError("Dangling Vulkan link")
            if not member.isfile():
                if member.isdir():
                    member.mode = 0o755
                out.addfile(member)
                continue
            data = inp.extractfile(member).read()
            if member.name == "checksums":
                data = b"".join(row for row in data.splitlines(True)
                                if row.decode().rstrip("\n").split("  ", 1)[1] not in excluded)
                member.size = len(data)
            if member.mode == 0o777:
                # Early Windows staging gave every runtime file the same mode.
                member.mode = 0o755 if data.startswith((b"#!", b"\x7fELF")) else 0o644
            if shareable(member):
                deduplicate(member, seen, hashlib.sha256(data).digest())
            out.addfile(member, None if member.islnk() else io.BytesIO(data))
    new = sha(tmp)
    if new == part["hash"]:
        tmp.unlink()
        return
    tmp.rename(folder / (new + ".tar.gz"))
    src.unlink()
    part.pop("zstd", None)
    part.update(hash=new, size=(folder / (new + ".tar.gz")).stat().st_size)


def alternative(folder, part):
    if "zstd" in part or part["size"] < 524288:
        return
    from compression import zstd
    path = folder / (part["hash"] + ".tar.gz")
    # Explicitly cap the window at the Go decoder's 8 MiB limit.
    compressor = zstd.ZstdCompressor(options={zstd.CompressionParameter.compression_level: 12,
                                       zstd.CompressionParameter.window_log: 23})
    with gzip.open(path, "rb") as source, tempfile.NamedTemporaryFile(dir=folder, delete=False) as f:
        while block := source.read(1024 * 1024):
            f.write(compressor.compress(block))
        f.write(compressor.flush())
        temp = Path(f.name)
    if temp.stat().st_size >= part["size"]:
        temp.unlink()
        return
    part["zstd"] = dict(hash=sha(temp), size=temp.stat().st_size)
    temp.replace(folder / (part["zstd"]["hash"] + ".tar.zst"))
