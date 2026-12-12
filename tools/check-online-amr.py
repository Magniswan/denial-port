import hashlib
import json
from pathlib import Path
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1]) as z:
    manifest = json.loads(z.read("manifest.json"))
    package = json.loads(Path(sys.argv[2]).read_bytes())
    for key in ("appid","version"):
        assert manifest[key] == package[key]
    assert z.read("assets/launcher-version").decode()==package["version"]
    assert z.read("assets/apply-launcher.sh") == (Path(__file__).resolve().parents[1] / "amr/apply-launcher.sh").read_bytes()
    assert all(not n.startswith("assets/launcher-icons/") for n in z.namelist())
    assert z.read("assets/install-denial.sh") == (Path(__file__).resolve().parents[1] / "amr/framework-launcher.sh").read_bytes()
    profiles = json.loads(z.read("assets/profiles.json"))
    family = z.read("assets/launcher-abi").decode()
    abi_path = (Path(sys.argv[3]) if len(sys.argv) > 3 else
                Path(__file__).resolve().parents[1] / "catalog/launcher-abis" / (family + ".json"))
    abi = json.loads(abi_path.read_bytes())
    assert family == abi_path.stem
    assert z.read("assets/install-profile.conf").decode().splitlines() == ["DENIAL_INSTALL_ROOT=" + abi["installRoot"]]
    assert profiles and all(p["arch"] in abi["kernelArches"] and p["compatible"] and p["kernel"]
                            and "apps" not in p for p in profiles)
    for path, cert in manifest["cert"].items():
        data = z.read(path)
        assert len(data)==cert["size"] and hashlib.md5(data).hexdigest()==cert["md5"]
    # Falcon CLI 1.0.32 copies its root icon separately from the certified
    # runtime payloads (src/steps/manifest.js). No other payload may be omitted.
    payloads = {i.filename for i in z.infolist() if not i.is_dir()} - {"manifest.json", manifest["icon"]}
    assert payloads == set(manifest["cert"])
    assert z.read(manifest["icon"]).startswith(b"\x89PNG\r\n\x1a\n")
    assert z.testzip() is None
    for name in ("assets/install-online.sh","assets/denial-fetch","assets/ca.pem","assets/install-profile.conf","libs/libjsapi_denial_port.so","app.js.bin"):
        assert z.getinfo(name).file_size > 0, name
    for name in ("assets/denial-fetch","libs/libjsapi_denial_port.so"):
        elf = z.read(name)
        assert elf[:4] == b"\x7fELF" and elf[4] == abi["elfClass"] and elf[5] == 1
        assert int.from_bytes(elf[18:20],"little") == abi["elfMachine"]
    assert all(not n.endswith((".tar.gz",".zip")) for n in z.namelist())
    assert Path(sys.argv[1]).stat().st_size < 10_000_000
