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
        "assets/display-session",
        "assets/flutter-gpu.sha256",
        "assets/mali/libEGL.so.1",
        "assets/fonts.conf",
        "assets/sources.html",
        "assets/denial-flutter-engine-source-lock.json",
        "assets/denial-rk3562-packaging-source.zip",
    ):
        if not amr.getinfo(path).file_size:
            raise ValueError(f"Empty AMR entry: {path}")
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
