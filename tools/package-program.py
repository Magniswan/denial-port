import hashlib
import json
import re
import sys
import tarfile
from pathlib import Path

root, output, package = map(Path, sys.argv[1:])
snapshot = (root / "denial-shell-aot.so").read_bytes()
features = re.findall(rb"product[^\0]{0,240}arm64[^\0]{0,80}", snapshot)
if not any(b" linux no-compressed-pointers" in value for value in features):
    raise ValueError("Shell snapshot is not Linux ARM64 without compressed pointers")
(root / "release.json").write_text(package.read_text(encoding="utf-8"), encoding="utf-8")
files = sorted(path for path in root.rglob("*") if path.is_file() and path.name != "files.sha256")
(root / "files.sha256").write_text("".join(
    f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.relative_to(root).as_posix()}\n"
    for path in files
), encoding="utf-8")
with tarfile.open(output, "w:gz") as archive:
    for path in sorted(root.rglob("*")):
        if path.is_file():
            info = archive.gettarinfo(str(path), path.relative_to(root).as_posix())
            info.uid = info.gid = 0
            info.uname = info.gname = "root"
            info.mode = 0o700 if path.suffix == ".sh" or path.name in {
                "deniald", "display-session", "aot-check", "settings-egl-check", "wpa-set-psk"
            } else 0o600
            with path.open("rb") as stream:
                archive.addfile(info, stream)
print(f"Packed independent program {json.loads(package.read_text(encoding='utf-8'))['version']}")
