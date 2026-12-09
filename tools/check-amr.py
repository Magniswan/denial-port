import hashlib
import io
import json
import re
import sys
import tarfile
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
            raise ValueError(f"Missing launcher binding: {symbol!r}")
    for name in ("libs/libjsapi_denial_port.so", "assets/install-denial.sh", "assets/install-profile.conf"):
        if not amr.getinfo(name).file_size:
            raise ValueError(f"Empty installer entry: {name}")
    if "assets/run-denial.sh" in amr.namelist() or "assets/deniald" in amr.namelist():
        raise ValueError("Runtime files must be installed from the program archive")
    hashes = dict(line.split(maxsplit=1)[::-1] for line in amr.read("assets/payload.sha256").decode().splitlines())
    for name in ("program.tar.gz", "denial-runtime.tar.gz", "desktop-apps.tar.gz"):
        digest = hashlib.sha256()
        with amr.open(f"assets/{name}") as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                digest.update(chunk)
        if digest.hexdigest() != hashes[name]:
            raise ValueError(f"Invalid installation payload: {name}")
    if hashes["denial-runtime.tar.gz"] != expected_hash.lower():
        raise ValueError("Packaged runtime differs from the verified input")
    with tarfile.open(fileobj=io.BytesIO(amr.read("assets/program.tar.gz")), mode="r:gz") as program:
        def read(name):
            return program.extractfile(name).read()

        for member in program.getmembers():
            if member.name.startswith("/") or ".." in Path(member.name).parts or not member.isfile():
                raise ValueError(f"Unsafe program archive entry: {member.name}")
        for line in read("files.sha256").decode().splitlines():
            digest, name = line.split(maxsplit=1)
            if hashlib.sha256(read(name)).hexdigest() != digest:
                raise ValueError(f"Program file checksum differs: {name}")
        for name in ("run-denial.sh", "desktop-runtime.sh", "desktop-app.sh", "denial-command.sh",
                     "pen-hardware.sh", "pen-system.sh", "pen-wifi.sh", "touch-runtime.sh", "audio-runtime.sh",
                     "bluetooth-runtime.sh", "pipewire-runtime.sh", "flutter-gpu.sha256", "panel-profile.awk", "fonts.conf",
                     "sources.html", "denial-rk3562-packaging-source.zip",
                     "denial-flutter-engine-source-lock.json", "release.json"):
            if not read(name):
                raise ValueError(f"Empty installed program file: {name}")
        for name in ("deniald", "display-session", "aot-check", "wpa-set-psk", "settings-egl-check",
                     "settings-gpu/libEGL.so.1", "mali/libEGL.so.1", "denial-shell-aot.so"):
            elf = read(name)
            if elf[:6] != b"\x7fELF\x02\x01" or int.from_bytes(elf[18:20], "little") != 183:
                raise ValueError(f"Program component is not ARM64: {name}")
        if read("settings-gpu/libEGL.so.1") != read("settings-gpu/libwayland-egl.so.1"):
            raise ValueError("Private EGL bridge copies differ")
        features = re.findall(rb"product[^\0]{0,240}arm64[^\0]{0,80}", read("denial-shell-aot.so"))
        if not any(b" linux no-compressed-pointers" in value for value in features):
            raise ValueError("Shell VM snapshot is incompatible with the Linux engine")
        candidate = json.loads(read("denial-compositor-candidate.json"))
        for name, field in [("deniald", "binarySha256"), ("denial-shell-aot.so", "shellSha256"),
                            ("denial-compositor-source.zip", "sourceSha256")]:
            if hashlib.sha256(read(name)).hexdigest() != candidate[field]:
                raise ValueError(f"Candidate checksum differs: {name}")
        if len(candidate["sourceCommit"]) != 40:
            raise ValueError("Missing compositor source commit")
        if json.loads(read("release.json"))["version"] != identity["version"]:
            raise ValueError("Program and AMR version differ")
    bad_entry = amr.testzip()
    if bad_entry is not None:
        raise ValueError(f"Invalid ZIP CRC: {bad_entry}")
print("Validated installer AMR, independent program, Linux ARM64 snapshot and payload checksums")
