"""Read device recipes and project them into protocol-v1 catalogs."""
import argparse
import json
from pathlib import Path, PurePosixPath
import re

CATALOG = Path(__file__).resolve().parent
ID = re.compile(r"[a-z0-9][a-z0-9.-]{0,63}")
FIELDS = ("profile", "arch", "kernel", "compatible", "protocol", "version")
DEFAULT_PREPARE = "catalog/prepare-orange.sh"


def prepare_script(profile):
    return profile.get("prepare", DEFAULT_PREPARE)


def names(items):
    return (isinstance(items, list) and all(isinstance(i, str) and ID.fullmatch(i) for i in items)
            and len(set(items)) == len(items))


def load_catalog(root=CATALOG):
    apps = {}
    for app in json.loads((root / "apps.json").read_bytes()):
        part = app["part"]
        path = PurePosixPath(app["executable"])
        if (not ID.fullmatch(part) or part in apps or not 0 < len(app["title"].encode()) <= 128
                or path.parts[:2] != ("desktop-apps", "opt") or len(path.parts) < 4
                or ".." in path.parts or str(path) != app["executable"]):
            raise ValueError(f"Invalid app entry: {part}")
        apps[part] = app
    profiles = {}
    targets = set()
    for path in sorted((root / "profiles").glob("*.json")):
        profile = json.loads(path.read_bytes())
        key = profile["profile"]
        target = tuple(profile[k] for k in ("protocol", "arch", "kernel", "compatible"))
        base = profile["baseParts"]
        devices = profile["deviceParts"]
        if (not ID.fullmatch(key) or key != path.stem or target in targets or profile["protocol"] != 1
                or not all(isinstance(s, str) and s.strip() for s in target[1:])
                or not ID.fullmatch(profile["launcherAbi"])
                or not re.fullmatch(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)", profile["version"])
                or not names(base) or not base or base[0] != "shared" or "program" not in base
                or not names(devices) or "program" not in devices or "shared" in devices
                or not names(profile["apps"]) or not set(profile["apps"]) <= apps.keys()
                or set(base).intersection(profile["apps"])):
            raise ValueError(f"Invalid or ambiguous device profile: {path.name}")
        if "prepare" in profile:
            prepare = profile["prepare"]
            if (not isinstance(prepare, str) or PurePosixPath(prepare).is_absolute()
                    or not (root.parent / prepare).is_file()):
                raise ValueError(f"Missing prepare script for {key}: {prepare}")
        targets.add(target)
        abi = json.loads((root / "launcher-abis" / (profile["launcherAbi"] + ".json")).read_bytes())
        if profile["arch"] not in abi["kernelArches"]:
            raise ValueError(f"Launcher ABI does not match the kernel architecture of {key}")
        profiles[key] = profile
    return profiles, apps


def release_header(profile, apps):
    return {**{k: profile[k] for k in FIELDS}, "apps": [apps[a] for a in profile["apps"]]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Generate the offline catalog for one launcher ABI")
    parser.add_argument("launcher_abi")
    parser.add_argument("output", type=Path)
    parser.add_argument("--framework-only", action="store_true")
    args = parser.parse_args()
    profiles, apps = load_catalog()
    entries = [release_header(p, apps) for p in profiles.values() if p["launcherAbi"] == args.launcher_abi]
    if args.framework_only:
        for entry in entries:
            entry.pop("apps")
    if not entries:
        parser.error(f"No profiles use {args.launcher_abi}")
    args.output.write_text(json.dumps(entries, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
