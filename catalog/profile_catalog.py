"""Read device recipes and project them into protocol-v1 catalogs."""
import argparse
import json
from pathlib import Path, PurePosixPath
import re
import shlex

CATALOG = Path(__file__).resolve().parent
ID = re.compile(r"[a-z0-9][a-z0-9.-]{0,63}")
FIELDS = ("profile", "arch", "kernel", "compatible", "protocol", "version")


def names(items):
    return (isinstance(items, list) and all(isinstance(i, str) and ID.fullmatch(i) for i in items)
            and len(set(items)) == len(items))


DEFAULTS = {"weston": False, "volumeKeys": False, "touchName": "",
            "orientation": "portrait", "keepBluealsa": False}


def validate_hardware(p):
    if not isinstance(p.get("hardware"), dict):
        raise ValueError("Missing hardware recipe: " + p["profile"])
    h = {**DEFAULTS, **p["hardware"]}
    flags = {"weston", "volumeKeys", "keepBluealsa", "upower", "systemPower", "sessionAuth", "customBluealsa", "ondemand", "hynitronWake", "sensorSysfs"}
    keys = flags | {"orientation", "touchName", "gpu", "home", "power", "powerName", "wifi", "volume", "aacRate"}
    if (set(h) != keys or any(type(h[k]) is not bool for k in flags)
            or h["orientation"] not in ("portrait", "firmware", "90", "270")
            or (h["keepBluealsa"] and h["customBluealsa"])
            or (h["volumeKeys"] and h["volume"] != "firmware")
            or not isinstance(h["touchName"], str)
            or not re.fullmatch(r"[a-zA-Z0-9_-]{0,64}", h["touchName"])
            or h["gpu"] not in ("orange", "y02") or h["wifi"] not in ("bes2600", "generic")
            or type(h["aacRate"]) is not int or h["volume"] not in ("firmware", "none") or h["aacRate"] not in (0, 44100, 48000)
            or not all(re.fullmatch(r"[a-zA-Z0-9_-]+", h[k]) for k in ("home", "power"))
            or not re.fullmatch(r"[a-zA-Z0-9_ -]+", h["powerName"])
            or not re.fullmatch(r"[a-zA-Z0-9_.,+-]+", p["compatible"])
            or not re.fullmatch(r"[a-zA-Z0-9_.+-]+", p["kernel"])
            or p["arch"] != "aarch64"
            or {k for k in p["baseParts"] if k.startswith("gpu-")} != {"gpu-" + h["gpu"]}
            or not {"program", "device-session", "compositor", "gpu-" + h["gpu"]} <= set(p["deviceParts"])
            # Only the Y02 V10 recipe has a build-independent GPU preflight.
            or (h["gpu"] == "y02" and not p.get("kernelBuild")
                and (p["profile"], p["compatible"], p["kernel"]) !=
                ("rk3562-y02-v10", "rockchip,rk3562-y02-v10", "5.10.160"))
            or ("kernelBuild" in p and not re.fullmatch(r"[A-Za-z0-9 #:+._-]{1,180}",p["kernelBuild"]))):
        raise ValueError("Invalid hardware recipe: " + p["profile"])


def device_files(p, folder):
    """Emit only validated constants. Consumers independently check the running firmware."""
    validate_hardware(p)
    h = p["hardware"]
    values = {**DEFAULTS, **h, "compatible":p["compatible"], "arch":p["arch"], "kernel":p["kernel"],
              "kernelBuild":p.get("kernelBuild", "")}
    values = {k: str(int(v)) if isinstance(v, bool) else str(v) for k,v in values.items()}
    folder.mkdir(parents=True, exist_ok=True)
    shell = "".join(f"pen_{k}={shlex.quote(v)}\n" for k,v in values.items())
    shell += r"""pen_matches() {
    [ "$(uname -m)" = "$pen_arch" ] && [ "$(uname -r)" = "$pen_kernel" ] &&
        { [ -z "$pen_kernelBuild" ] || [ "$(uname -v)" = "$pen_kernelBuild" ]; } &&
        tr '\000' '\n' </proc/device-tree/compatible | grep -Fxq -- "$pen_compatible"
}
"""
    (folder / "device-profile.sh").write_bytes(shell.encode())
    header = "".join(f"#define PEN_{k} {json.dumps(values[k])}\n"
                     for k in ("home","power","powerName","compatible","arch","kernel","kernelBuild","hynitronWake","weston","volumeKeys"))
    (folder / "device-profile.h").write_bytes(header.encode())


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
        targets.add(target)
        abi = json.loads((root / "launcher-abis" / (profile["launcherAbi"] + ".json")).read_bytes())
        if profile["arch"] not in abi["kernelArches"]:
            raise ValueError(f"Launcher ABI does not match the kernel architecture of {key}")
        if "hardware" in profile:
            validate_hardware(profile)
        profiles[key] = profile
    return profiles, apps


def release_header(profile, apps):
    return {**{k: profile[k] for k in (*FIELDS, "kernelBuild") if k in profile}, "apps": [apps[a] for a in profile["apps"]]}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Generate the offline catalog for one launcher ABI")
    parser.add_argument("launcher_abi")
    parser.add_argument("output", type=Path)
    parser.add_argument("--framework-only", action="store_true")
    parser.add_argument("--device", help="emit build inputs for a single board into OUTPUT")
    args = parser.parse_args()
    profiles, apps = load_catalog()
    if args.device:
        if profiles[args.device]["launcherAbi"] != args.launcher_abi:
            parser.error("Incompatible launcher")
        device_files(profiles[args.device], args.output)
        raise SystemExit
    entries = [release_header(p, apps) for p in profiles.values() if p["launcherAbi"] == args.launcher_abi]
    if args.framework_only:
        for entry in entries:
            entry.pop("apps")
    if not entries:
        parser.error(f"No profiles use {args.launcher_abi}")
    args.output.write_text(json.dumps(entries, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
