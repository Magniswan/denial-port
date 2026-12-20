"""Build a board from a validated desktop base. Staging must be on native Linux."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tarfile
import tempfile

from compact_parts import compact, alternative
from device_parts import split_program, EXTRA
from part_archive import finish_release, sha, share_blobs

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "catalog"))
from profile_catalog import CATALOG, load_catalog, device_files, release_header
compose = runpy.run_path(str(ROOT / "tools/compose-release.py"))["compose"]


def install(src, dest, mode=0o644):
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(src, dest)
    dest.chmod(mode)


def y02_gpu(archive, dest):
    pins = ROOT / "amr/y02-gpu.sha256"
    expected = {name: digest for digest, name in (line.split() for line in pins.read_text().splitlines())}
    with tarfile.open(archive, "r:*") as t:
        for member in t:
            if member.name not in expected or not member.isfile() or member.size > 32*1024*1024:
                raise ValueError(f"Unexpected GPU entry: {member.name}")
            data = t.extractfile(member).read()
            if hashlib.sha256(data).hexdigest() != expected.pop(member.name):
                raise ValueError(f"GPU file mismatch: {member.name}")
            file = dest / member.name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_bytes(data)
            file.chmod(0o644)
    if expected:
        raise ValueError(f"Missing GPU files: {list(expected)}")


def program_source(base, parts, dest):
    # Both monolithic and already split desktop bases can be used.
    for name in ["program", *(k for k in EXTRA if k in parts)]:
        part = parts[name]
        path = base.parent / (part["hash"] + ".tar.gz")
        if path.stat().st_size != part["size"] or sha(path) != part["hash"]:
            raise ValueError("Invalid input: " + name)
        with tarfile.open(path, "r:gz") as t:
            if "shared-links" in t.getnames():
                raise ValueError("Unexpected shared links in " + name)
            t.extractall(dest, filter="data")
    (dest/"checksums").unlink(missing_ok=True)


def stage_device(args, p, apps, work, parts):
    tree = work / "program/tree"
    program_source(args.base, parts, tree.parent)
    if any(f.stat().st_mode & 0o002 for f in tree.rglob("*") if f.is_file() and not f.is_symlink()
           and f.name != "files.sha256"):
        raise ValueError("Use a normalized Linux program base with no world-writable files")
    device_files(p, tree)
    gpu = p["hardware"]["gpu"]
    changed = {"program":tree.parent}
    reuse = set()
    if args.reuse_rk_codecs:
        if "rk3562-codecs" not in p["deviceParts"] or "piliplus" not in p["apps"]:
            raise ValueError("The profile must declare the codecs and PiliPlus")
        # Keep the optional user-space codec ABI separate from GPU/kernel modules.
        codec = parts["rk3562-codecs"]
        archive = args.base.parent / (codec["hash"] + ".tar.gz")
        with tarfile.open(archive, "r:gz") as t:
            libs = {"tree/components/rk3562-codecs/rk-codecs/" + lib for lib in
                    ("librockchip_mpp.so.1","libavcodec.so.59","libavutil.so.57")}
            if {f.name for f in t if f.isfile() and f.name.startswith("tree/")} != libs:
                raise ValueError("Unexpected codec files")
            for name in libs:
                header = t.extractfile(name).read(20)
                if header[:6] != bytes.fromhex("7f454c460201") or header[18:20] != bytes.fromhex("b700"):
                    raise ValueError("Expected ARM64 codecs")
        reuse.add("rk3562-codecs")
    if gpu == "y02":
        if not args.gpu:
            raise ValueError("Provide the pinned GPU archive with --gpu")
        changed["gpu-y02"] = work / "gpu-y02"
        y02_gpu(args.gpu, changed["gpu-y02"] / "tree/gpu-y02")
        (tree/"flutter-gpu.sha256").unlink(missing_ok=True)
        for name in ("y02-gpu.sh","y02-gpu.sha256"):
            install(ROOT / "amr" / name, tree / name)
    else:
        if "gpu-orange" not in parts or not (tree/"flutter-gpu.sha256").is_file():
            raise ValueError("Orange backend requires a verified Orange GPU base")
        reuse.add("gpu-orange")
    for name in ("run-denial", "desktop-runtime", "desktop-app", "pen-system", "pen-wifi",
                 "pen-hardware", "bluetooth-runtime", "pipewire-runtime"):
        install(ROOT / "amr" / (name+".sh"), tree / (name+".sh"), 0o755)
    install(ROOT / "tools/upower-service.sh", tree / "services/upower-service.sh", 0o755)
    prepare = p.get("prepare") or ("catalog/prepare-" + gpu + ".sh")
    prepare_path = (ROOT / prepare).resolve()
    if ROOT not in prepare_path.parents or not prepare_path.is_file():
        raise ValueError("Invalid prepare script: " + str(prepare))
    install(prepare_path, tree / "prepare-device.sh", 0o755)
    (tree / "release.json").write_text(json.dumps(p, indent=2)+"\n")
    subprocess.run([args.cxx, "-std=c++17", "-O2", "-static", "-s", "-include",
                    tree/"device-profile.h", ROOT/"amr/display-session.cpp", "-o", tree/"display-session"], check=True)
    (tree/"device-profile.h").unlink()
    binary = args.compositor.read_bytes()
    if (binary[:6] != b"\x7fELF\x02\x01" or binary[18:20] != b"\xb7\x00" or
            (p["hardware"]["sessionAuth"] and (b"DENIAL_PEN_SESSION_AUTH" not in binary
                                              or p["compatible"].encode() not in binary))):
        raise ValueError("Rebuild the AArch64 compositor with the target board allowlist")
    install(args.compositor, tree/"deniald", 0o755)
    meta = {"binarySha256":sha(tree/"deniald"), "target":"aarch64-unknown-linux-gnu"}
    (tree/"denial-compositor-candidate.json").write_text(json.dumps(meta, indent=2)+"\n")
    kit = tree/"app-center"
    if args.fetch_dir:
        for name in ("denial-fetch","ca.pem","go-LICENSE"):
            install(args.fetch_dir/name, kit/name, 0o755 if name=="denial-fetch" else 0o644)
    else:
        subprocess.run(["sh", ROOT/"tools/build-fetch.sh", kit], check=True)
    if (kit/"denial-fetch").read_bytes()[18:20] != b"\xb7\x00":
        raise ValueError("AArch64 downloader required")
    for name, dst in (("install-online.sh","install-online.sh"),("app-center.sh","bridge.sh")):
        install(ROOT/"amr"/name, kit/dst, 0o755)
    abi = json.loads((CATALOG/"launcher-abis"/(p["launcherAbi"]+".json")).read_bytes())
    (kit/"install-profile.conf").write_text("DENIAL_INSTALL_ROOT="+abi["installRoot"]+"\n")
    preview = [release_header(v, apps) for v in load_catalog(args.catalog)[0].values() if v["launcherAbi"] == p["launcherAbi"]]
    (kit/"profiles.json").write_text(json.dumps(preview, ensure_ascii=False)+"\n")
    for name, folder in split_program(tree).items():
        changed[name] = folder.parent
    return changed, reuse


def build(args):
    profiles, apps = load_catalog(args.catalog)
    p = profiles[args.profile]
    old = json.loads(args.base.read_bytes())
    parts = {part["name"]:part for part in old["parts"]}
    if old["arch"] != p["arch"] or old["kernel"] != p["kernel"] or old["protocol"] != p["protocol"]:
        raise ValueError("Select a compatible desktop base")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp, tempfile.TemporaryDirectory(dir=args.output.parent) as stage:
        work = Path(tmp)
        check = work/"mode"
        check.touch(mode=0o600)
        if check.stat().st_mode & 0o077:
            raise ValueError("Use TMPDIR on native Linux")
        changed, reuse = stage_device(args, p, apps, work, parts)
        out = Path(stage)/"release"
        compose(args.catalog, p["profile"], args.base, out, changed, reuse)
        manifest = out/"release.json"
        release = json.loads(manifest.read_bytes())
        def optimize(part):
            if part["name"] in ("desktop", "runtime") and "desktop-tools" not in parts:
                compact(out, part)
            if args.zstd:
                alternative(out, part)
        with ThreadPoolExecutor(max_workers=2) as pool:
            list(pool.map(optimize, release["parts"]))
        manifest.write_text(json.dumps(release, ensure_ascii=False, indent=2)+"\n")
        share_blobs(out, [args.base.parent, *args.share])
        finish_release(out, args.output)
        for key in ("gzip", "zstd"):
            size = sum(item.get(key, item)["size"] for item in release["parts"] if item["name"] in p["baseParts"])
            print(f"{key} base download: {size/1048576:.2f} MiB")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile")
    parser.add_argument("base", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--compositor", type=Path, required=True)
    parser.add_argument("--catalog", type=Path, default=CATALOG)
    parser.add_argument("--reuse-rk-codecs", action="store_true", help="reuse matching RK3562 user-space codecs after checking ABI")
    parser.add_argument("--gpu", type=Path)
    parser.add_argument("--fetch-dir", type=Path)
    parser.add_argument("--cxx", default="aarch64-linux-gnu-g++")
    parser.add_argument("--zstd", action="store_true", help="also emit Zstandard variants (Python 3.14+)")
    parser.add_argument("--share", type=Path, action="append", default=[])
    build(parser.parse_args())
