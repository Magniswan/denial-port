"""Stable ownership of files in the desktop base, independent of board."""
import hashlib
import shutil

EXTRA = ("compositor", "shell-aot", "bluetooth-audio", "app-center", "desktop-tools", "device-session")
# Lavapipe remains available as a fallback. None of these vendors serves Mali.
UNUSED_VULKAN = {
    "desktop-apps/usr/" + path
    for driver in ("broadcom", "freedreno", "radeon")
    for path in (f"lib/aarch64-linux-gnu/libvulkan_{driver}.so",
                 f"share/vulkan/icd.d/{driver}_icd.aarch64.json")
}


def owner(name):
    if name in ("deniald", "denial-compositor-candidate.json"):
        return "compositor"
    if name in ("denial-shell-aot.so", "shell-fonts"):
        return "shell-aot"
    if name in ("bluetooth-audio", "app-center"):
        return name
    if name in ("display-session", "device-profile.sh", "y02-gpu.sh", "y02-gpu.sha256", "flutter-gpu.sha256"):
        return "device-session"
    if name in ("release.json", "files.sha256") or name.endswith(
            (".sh", ".sha256", ".awk", ".conf", ".tsv")):
        return "program"
    return "desktop-tools"


def split_program(tree):
    # Keep the inner checksum list consistent even for incremental staging.
    rows = []
    for path in sorted(tree.rglob("*")):
        if path == tree / "files.sha256" or path.is_symlink() or not path.is_file():
            continue
        with path.open("rb") as f:
            rows.append(f"{hashlib.file_digest(f, 'sha256').hexdigest()}  {path.relative_to(tree).as_posix()}\n")
    (tree / "files.sha256").write_text("".join(rows))
    folders = {name:tree.parent.parent / name / "tree" for name in EXTRA}
    for folder in folders.values():
        folder.mkdir(parents=True)
    for path in list(tree.iterdir()):
        name = owner(path.name)
        if name != "program":
            shutil.move(path, folders[name] / path.name)
    # The ABI preview carries version numbers. Keep the helper binary stable on script updates.
    (tree / "app-center").mkdir()
    (folders["app-center"] / "app-center/profiles.json").rename(tree / "app-center/profiles.json")
    for name, folder in folders.items():
        if not any(folder.iterdir()):
            raise ValueError(f"Missing files for {name}")
    return folders
