"""Append a content-addressed release block, retaining other device profiles and history."""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
import re
import zipfile
from pathlib import Path

from profile_catalog import CATALOG, load_catalog
from server import verify_chain


@contextmanager
def catalog_lock(state):
    state.mkdir(parents=True, exist_ok=True)
    with (state / "catalog.lock").open("a+b") as lock:
        if os.name == "nt":
            import msvcrt
            if lock.tell() == 0:
                lock.write(b"\0")
                lock.flush()
            lock.seek(0)
            msvcrt.locking(lock.fileno(), msvcrt.LK_LOCK, 1)
        else:
            import fcntl
            fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def launcher_target(path, release, catalog_root):
    profiles, _ = load_catalog(catalog_root)
    profile = profiles[release["profile"]]
    with zipfile.ZipFile(path) as z:
        ident = json.loads(z.read("manifest.json"))
        family = z.read("assets/launcher-abi").decode() if "assets/launcher-abi" in z.namelist() else "falcon-aarch64-glibc"
        if profile["launcherAbi"] != family or any(profile[k] != release[k] for k in ("arch", "compatible", "kernel", "protocol")):
            raise ValueError("AMR ABI or device identity does not match the release profile")
        abi = json.loads((catalog_root / "launcher-abis" / (family + ".json")).read_bytes())
        for name in ("libs/libjsapi_denial_port.so", "assets/denial-fetch"):
            with z.open(name) as binary:
                elf = binary.read(20)
            if (elf[:4] != b"\x7fELF" or elf[4:6] != bytes((abi["elfClass"], 1))
                    or int.from_bytes(elf[18:20], "little") != abi["elfMachine"]):
                raise ValueError(f"{name} does not match {family}")
        if z.testzip() is not None:
            raise ValueError("Damaged AMR")
    appid, version = ident["appid"], ident["version"]
    if (appid != "8001779591038452" or not re.fullmatch(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)", version)
            or path.name != appid + "." + version.replace(".", "_") + ".amr"):
        raise ValueError("AMR identity or filename is invalid")
    return dict(appid=appid, version=version, abi=family, hash=hashlib.sha256(path.read_bytes()).hexdigest(), size=path.stat().st_size)


def append_release(args):
    catalog = args.state / "catalog.json"
    blocks = args.state / "blocks"
    blocks.mkdir(exist_ok=True)
    entries = json.loads(catalog.read_bytes()) if catalog.exists() else []
    release = json.loads(args.release.read_bytes())
    mirrors = json.loads(args.mirrors.read_bytes())
    previous = next((e for e in entries if e["block"]["profile"] == release["profile"]), None)
    same_version = previous and previous["block"]["version"] == release["version"]
    if previous:
        verify_chain(previous, blocks)
        if same_version:
            content = {k:v for k,v in previous["block"].items() if k not in ("sequence", "previous")}
            if content != {k:v for k,v in release.items() if k not in ("sequence", "previous")}:
                raise ValueError("Version is already sealed with different inputs")
            release = previous["block"]
    if not same_version:
        release["sequence"] = previous["block"]["sequence"] + 1 if previous else 1
        release["previous"] = previous["hash"] if previous else "0" * 64
    encoded = json.dumps(release, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode()
    digest = hashlib.sha256(encoded).hexdigest()
    entry = dict(hash=digest, block=release, mirrors=mirrors)
    notes = args.catalog / "changelog.json"
    if notes.exists():
        changes = json.loads(notes.read_bytes())
        if (not isinstance(changes, list) or len(changes) > 24 or any(
                not isinstance(c, dict) or set(c) != {"component", "version", "title", "text"}
                or c["component"] not in ("launcher", "framework")
                or not all(isinstance(c[k], str) for k in ("version", "title", "text"))
                or not re.fullmatch(r"\d+\.\d+\.\d+", c["version"])
                or not 0 < len(c["title"].encode()) <= 120 or not 0 < len(c["text"].encode()) <= 1200
                for c in changes)):
            raise ValueError("Invalid release notes")
        entry["changelog"] = changes
    if args.launcher:
        entry["launcher"] = launcher_target(args.launcher, release, args.catalog)
    elif previous and "launcher" in previous:
        entry["launcher"] = previous["launcher"]
    block = blocks / (digest + ".json")
    if block.exists():
        if block.read_bytes() != encoded:
            raise ValueError("Stored block differs")
    else:
        pending = block.with_suffix(".new")
        pending.write_bytes(encoded)
        pending.replace(block)
    verify_chain(entry, blocks)
    entries = [e for e in entries if e["block"]["profile"] != release["profile"]] + [entry]
    temp = catalog.with_suffix(".new")
    temp.write_text(json.dumps(entries, sort_keys=True, ensure_ascii=False) + "\n", encoding="utf-8")
    temp.replace(catalog)
    print("Release block", digest)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("release", type=Path)
    parser.add_argument("mirrors", type=Path)
    parser.add_argument("state", type=Path)
    parser.add_argument("--launcher", type=Path, help="Falcon AMR served by the release mirrors")
    parser.add_argument("--catalog", type=Path, default=CATALOG)
    args = parser.parse_args()
    with catalog_lock(args.state):
        append_release(args)
