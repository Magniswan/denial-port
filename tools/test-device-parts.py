"""Verify paired board releases and the AMR's real ARM64 Zstandard reader on Linux."""
import argparse
import gzip
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tarfile
import tempfile
import zipfile

from part_archive import blobs, sha
ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "catalog"))
from profile_catalog import load_catalog, release_header

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("amr", type=Path)
parser.add_argument("releases", nargs="+", type=Path)
parser.add_argument("--qemu",type=Path,default=ROOT.parent/"downloads/qemu-host/usr/bin/qemu-aarch64")
args = parser.parse_args()
profiles, apps = load_catalog()
checked = set()
common = {}
with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    with zipfile.ZipFile(args.amr) as amr:
        reader = Path(amr.extract("assets/denial-fetch", folder))
        reader.chmod(0o700)
        embedded = json.loads(amr.read("assets/profiles.json"))
    for release in args.releases:
        block = json.loads((release/"release.json").read_bytes())
        profile = profiles[block["profile"]]
        assert any(p["profile"] == profile["profile"] for p in embedded)
        for k,v in release_header(profile,apps).items():
            assert block[k] == v, k
        parts = {p["name"]:p for p in block["parts"]}
        assert set(profile["baseParts"]) == {k for k,v in parts.items()
            if not v.get("component") and k not in profile["apps"]}
        block.update(sequence=1,previous="0"*64)
        raw = json.dumps(block, sort_keys=True, separators=(",",":")).encode()
        entry = folder/"catalog.json"
        entry.write_text(json.dumps(dict(hash=hashlib.sha256(raw).hexdigest(),block=block,
                                    mirrors=[dict(url="https://example.invalid")]),
                                    sort_keys=True,separators=(",",":")))
        for name,p in parts.items():
            for filename,meta in blobs(p):
                file = release/filename
                assert file.stat().st_size == meta["size"] and sha(file) == meta["hash"], file
            if name in profile["baseParts"] and name not in profile["deviceParts"]:
                assert common.setdefault(name,p) == p, name
            if p["hash"] in checked:
                continue
            checked.add(p["hash"])
            archive = release/(p["hash"]+".tar.gz")
            if name in ("program","device-session","gpu-y02","bluetooth-audio","desktop-tools","app-center"):
                with tarfile.open(archive) as tar:
                    assert all(not m.isfile() or not (m.mode & 2) for m in tar), name
            if "zstd" in p:
                alt = release/(p["zstd"]["hash"]+".tar.zst")
                with gzip.open(archive) as gz:
                    expected = hashlib.file_digest(gz,"sha256").digest()
                with subprocess.Popen([args.qemu,reader,"unpack-zstd",entry,name,alt],
                                      stdout=subprocess.PIPE) as process:
                    actual = hashlib.file_digest(process.stdout,"sha256").digest()
                    assert process.wait()==0 and actual == expected, name
        print("PASS",block["profile"],len(parts),"parts, program bytes", parts["program"]["size"])
print("PASS",len(checked),"distinct gzip archives. Checked all alternative tar streams, common parts:", sorted(common))
