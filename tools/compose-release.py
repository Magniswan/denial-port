"""Compose a device release from verified existing blobs and changed component trees."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import sys
import tarfile
import tempfile

from part_archive import archive, blobs, finish_release, sha

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "catalog"))
from profile_catalog import CATALOG, ID, load_catalog, names, release_header


def pack_changed(name, folder, stage, shared_archive, split_session=False):
    tree = folder / "tree"
    if not tree.is_dir():
        raise ValueError(f"{name} needs a tree/ directory")
    required = {"program": ["prepare-device.sh", "run-denial.sh"]}
    if split_session:
        required["device-session"] = ["display-session", "device-profile.sh"]
    else:
        required["program"].append("display-session")
    if any(not (tree / f).is_file() for f in required.get(name, [])):
        raise ValueError(f"{name} is missing required desktop startup files")
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp).resolve()
        shutil.copytree(tree, source / "tree", symlinks=True)
        linked = {}
        links_file = folder / "shared-links"
        if links_file.exists():
            with tarfile.open(shared_archive, "r:gz") as shared:
                pool = {m.name for m in shared if m.isfile()}
            root = source / "tree"
            for line in links_file.read_text(encoding="utf-8").splitlines():
                key, rel = line.split("\t")
                target = root / rel
                if (not re.fullmatch(r"[0-9a-f]{64}-(644|755)", key)
                        or "tree/" + key not in pool or Path(rel).as_posix() != rel
                        or Path(rel).is_absolute() or ".." in Path(rel).parts
                        or not target.parent.is_dir() or target.parent.resolve() != target.parent
                        or rel in linked):
                    raise ValueError(f"Invalid shared reference in {name}: {line}")
                # A materialized override is independent when its bytes or mode changed.
                if target.is_symlink() or (target.exists() and (
                        not target.is_file() or sha(target) != key[:64]
                        or (target.stat().st_mode & 0o777) != int(key[65:], 8))):
                    continue
                target.unlink(missing_ok=True)
                linked[rel] = key
            if linked:
                (source / "shared-links").write_text("".join(
                    f"{key}\t{rel}\n" for rel, key in sorted(linked.items())), encoding="utf-8")
        files = sorted(p for p in (source / "tree").rglob("*") if not p.is_symlink() and p.is_file())
        sums = {p.relative_to(source).as_posix(): sha(p) for p in files}
        sums.update({"tree/" + rel: key[:64] for rel, key in linked.items()})
        (source / "checksums").write_bytes("".join(
            f"{digest}  {rel}\n" for rel, digest in sorted(sums.items())).encode())
        return archive(name, source, stage)


def reuse(part, source, stage):
    for filename, meta in blobs(part):
        reuse_blob(part["name"], filename, meta, source, stage)


def reuse_blob(name, filename, part, source, stage):
    digest = part["hash"]
    if not re.fullmatch("[0-9a-f]{64}", digest):
        raise ValueError(f"Invalid hash for {name}")
    blob = source / filename
    if blob.stat().st_size != part["size"] or sha(blob) != digest:
        raise ValueError(f"Wrong size or digest for {blob}")
    target = stage / blob.name
    if not target.exists():
        try:
            os.link(blob, target)
        except OSError:
            shutil.copyfile(blob, target)


def compose(catalog, profile_id, base, output, changed, reuse_device, zstd=False):
    profiles, apps = load_catalog(catalog)
    profile = profiles[profile_id]
    old = json.loads(base.read_bytes())
    if old["arch"] != profile["arch"] or old["protocol"] != profile["protocol"]:
        raise ValueError("Base release architecture or protocol differs")
    source_profile = profiles[old["profile"]]
    new_target = any(old[k] != profile[k] for k in ("profile", "arch", "kernel", "compatible"))
    device_parts = set(source_profile["deviceParts"] + profile["deviceParts"])
    if not reuse_device <= device_parts or reuse_device.intersection(changed):
        raise ValueError("Invalid or conflicting --reuse-device-part")
    if "shared" in changed:
        raise ValueError("Rebuild the base set together when changing its shared hardlink pool")
    parts = {p["name"]: p for p in old["parts"]}
    for name, folder in changed.items():
        spec = folder / "part.json"
        meta = json.loads(spec.read_bytes()) if spec.exists() else parts.get(name, {})
        deps = meta.get("requires", [])
        if not ID.fullmatch(name) or not names(deps):
            raise ValueError(f"Invalid component description for {name}")
        if name in profile["apps"]:
            executable = folder / "tree" / apps[name]["executable"]
            if not executable.is_symlink() and (not executable.is_file() or not os.access(executable, os.X_OK)):
                raise ValueError(f"App entry missing or not executable: {executable}")
        parts[name] = {"name": name}
        if deps:
            parts[name]["requires"] = deps
        if meta.get("component"):
            parts[name]["component"] = True

    required = set(profile["baseParts"] + profile["apps"])
    visiting = set()
    ordered = {}

    def include(name):
        if name in ordered:
            return
        if name in visiting or name not in parts:
            raise ValueError(f"Cyclic or missing component: {name}")
        part = parts[name]
        if bool(part.get("component")) != (name not in required):
            raise ValueError(f"Wrong base/app/component role for {name}")
        if new_target and name in device_parts and name not in changed and name not in reuse_device:
            raise ValueError(f"Supply a target tree or explicitly reuse verified device part: {name}")
        visiting.add(name)
        for dep in part.get("requires", []):
            if not parts.get(dep, {}).get("component"):
                raise ValueError(f"{name} requires unknown or non-component {dep}")
            include(dep)
        visiting.remove(name)
        ordered[name] = part.copy()

    # Retain the base release's order when it already meets the dependency graph.
    include("shared")
    for name in parts:
        if name in required:
            include(name)
    if required - ordered.keys() or changed.keys() - ordered.keys() or reuse_device - ordered.keys():
        raise ValueError("Missing requested parts or unused overrides")
    # Walk the closure in base-manifest order so an unchanged release keeps its identity.
    selected = set(ordered)
    ordered = {}
    include("shared")
    for name in parts:
        if name in selected:
            include(name)
    if len(ordered) > 64:
        raise ValueError("Protocol v1 supports at most 64 parts")
    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=output.parent) as tmp:
        stage = Path(tmp) / "release"
        stage.mkdir()
        for name, part in ordered.items():
            if name in changed:
                part.update(pack_changed(name, changed[name], stage,
                                         base.parent / (parts["shared"]["hash"] + ".tar.gz"),
                                         "device-session" in profile["baseParts"]))
            else:
                reuse(part, base.parent, stage)
        if zstd:
            from compact_parts import alternative
            for part in ordered.values():
                alternative(stage, part)
        release = release_header(profile, apps)
        release["parts"] = list(ordered.values())
        manifest = stage / "release.json"
        manifest.write_text(json.dumps(release, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        finish_release(stage, output)
    print(f"{profile_id}: {len(ordered) - len(changed)} reused, {len(changed)} packaged -> {output}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("profile")
    parser.add_argument("base", type=Path, help="release.json with adjacent immutable archives")
    parser.add_argument("output", type=Path)
    parser.add_argument("--catalog", type=Path, default=CATALOG)
    parser.add_argument("--zstd", action="store_true", help="also emit Zstandard alternatives (Python 3.14+)")
    parser.add_argument("--part", action="append", default=[], metavar="ID=DIR")
    parser.add_argument("--reuse-device-part", action="append", default=[], metavar="ID")
    args = parser.parse_args()
    changes = {}
    try:
        for item in args.part:
            key, path = item.split("=", 1)
            if key in changes:
                raise ValueError(f"Duplicate --part {key}")
            changes[key] = Path(path)
        compose(args.catalog, args.profile, args.base, args.output, changes, set(args.reuse_device_part), args.zstd)
    except (ValueError, KeyError, OSError) as error:
        parser.exit(1, f"{error}\n")
