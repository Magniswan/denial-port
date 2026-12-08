"""The protocol-v1 component archive, shared by full and incremental builds."""
import gzip
import hashlib
import json
import os
from pathlib import Path
import tarfile
import tempfile


def sha(path):
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def finish_release(stage, target):
    if not target.exists():
        stage.rename(target)
        return
    release = json.loads((stage / "release.json").read_bytes())
    if release != json.loads((target / "release.json").read_bytes()):
        raise ValueError(f"{target} already contains a different release. Select a new release version or output.")
    for part in release["parts"]:
        blob = target / (part["hash"] + ".tar.gz")
        if blob.stat().st_size != part["size"] or sha(blob) != part["hash"]:
            raise ValueError(f"Damaged existing file: {blob}")


def share_blobs(folder, previous):
    """Keep per-release paths while storing each identical archive once on a volume."""
    release = json.loads((folder / "release.json").read_bytes())
    saved = 0
    with tempfile.TemporaryDirectory(dir=folder) as tmp:
        link = Path(tmp) / "linked"
        for part in release["parts"]:
            blob = folder / (part["hash"] + ".tar.gz")
            for root in previous:
                other = root / blob.name
                if not other.is_file():
                    continue
                if blob.samefile(other):
                    break
                if (other.stat().st_size != part["size"] or sha(other) != part["hash"]
                        or sha(blob) != part["hash"]):
                    continue
                try:
                    os.link(other, link)
                except OSError:
                    continue
                link.replace(blob)
                saved += part["size"]
                break
    return saved


def archive(name, folder, out):
    def metadata(info):
        info.uid = info.gid = info.mtime = 0
        info.uname = info.gname = ""
        return info

    result = out / (name + ".new")
    with result.open("wb") as raw, gzip.GzipFile(filename="", fileobj=raw, mode="wb", mtime=0, compresslevel=6) as gz:
        with tarfile.open(fileobj=gz, mode="w|") as tar:
            for path in sorted(folder.iterdir()):
                tar.add(path, arcname=path.name, filter=metadata)
    digest = sha(result)
    size = result.stat().st_size
    result.replace(out / (digest + ".tar.gz"))
    return dict(name=name, hash=digest, size=size)
