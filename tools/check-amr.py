import hashlib
import json
import sys
import zipfile
from pathlib import Path


archive, project, expected_hash = sys.argv[1:]
identity = json.loads(Path(project).read_text(encoding="utf-8"))
with zipfile.ZipFile(archive) as amr:
    manifest = json.loads(amr.read("manifest.json"))
    for field in ("appid", "version"):
        if manifest[field] != identity[field]:
            raise ValueError(f"AMR {field} differs from the project")
    app = amr.read("app.js.bin")
    for symbol in (b"pages/index/index.js", b"denial_port", b"__loadModuleDefault"):
        if symbol not in app:
            raise ValueError(f"Missing launcher binding in QuickJS bytecode: {symbol!r}")
    for path in (
        "libs/libjsapi_denial_port.so",
        "assets/run-denial.sh",
        "assets/touch-runtime.sh",
        "assets/audio-runtime.sh",
        "assets/bluetooth-runtime.sh",
        "assets/desktop-runtime.sh",
        "assets/desktop-app.sh",
        "assets/denial-command.sh",
        "assets/pen-hardware.sh",
        "assets/wpa-set-psk",
        "assets/settings-egl-check",
        "assets/settings-gpu/libEGL.so.1",
        "assets/settings-gpu/libwayland-egl.so.1",
        "assets/pen-system.sh",
        "assets/panel-profile.awk",
        "assets/display-session",
        "assets/flutter-gpu.sha256",
        "assets/mali/libEGL.so.1",
        "assets/fonts.conf",
        "assets/sources.html",
        "assets/denial-flutter-engine-source-lock.json",
        "assets/denial-rk3562-packaging-source.zip",
        "assets/deniald",
        "assets/denial-shell-aot.so",
        "assets/denial-compositor-source.zip",
        "assets/denial-compositor-candidate.json",
    ):
        if not amr.getinfo(path).file_size:
            raise ValueError(f"Empty AMR entry: {path}")
    if "assets/deniald" in amr.namelist():
        candidate = json.loads(amr.read("assets/denial-compositor-candidate.json"))
        for path, field in [("assets/deniald", "binarySha256"),
                            ("assets/denial-shell-aot.so", "shellSha256"),
                            ("assets/denial-compositor-source.zip", "sourceSha256")]:
            if hashlib.sha256(amr.read(path)).hexdigest() != candidate[field]:
                raise ValueError(f"Candidate checksum differs: {path}")
        if len(candidate["sourceCommit"]) != 40:
            raise ValueError("Missing compositor source commit")
    for path in ("assets/settings-gpu/libEGL.so.1", "assets/settings-egl-check"):
        elf = amr.read(path)
        if elf[:6] != b"\x7fELF\x02\x01" or int.from_bytes(elf[18:20], "little") != 183:
            raise ValueError(f"Settings GPU component is not little-endian ARM64: {path}")
    if amr.read("assets/settings-gpu/libEGL.so.1") != amr.read("assets/settings-gpu/libwayland-egl.so.1"):
        raise ValueError("Private EGL and Wayland-EGL bridge differ")
    with amr.open("assets/denial-runtime.tar.gz") as payload:
        digest = hashlib.sha256()
        for chunk in iter(lambda: payload.read(1024 * 1024), b""):
            digest.update(chunk)
    if digest.hexdigest() != expected_hash.lower():
        raise ValueError("Packaged Denial runtime SHA-256 differs from the input")
    bad_entry = amr.testzip()
    if bad_entry is not None:
        raise ValueError(f"Invalid ZIP CRC: {bad_entry}")
print("Validated Falcon manifest, launcher, embedded Denial runtime and source files")
