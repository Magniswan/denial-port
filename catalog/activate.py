"""Activate a staged Denial catalog and static blobs on a controller or direct mirror."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
from server import verify_chain

parser = argparse.ArgumentParser()
parser.add_argument("staging", type=Path)
parser.add_argument("role", choices=["controller","nat","p40"])
args = parser.parse_args()
stage = args.staging.resolve()
assert stage.parent == Path("/var/lib") and re.fullmatch(r"denial-staging-[0-9a-f]{16}",stage.name)
config,public = stage/"config",stage/"public"
web = Path("/var/www/denial-distribution")
app = Path("/opt/denial-catalog")
state = Path("/var/lib/denial-catalog")
lock = open("/run/lock/denial-catalog.lock","a")
fcntl.flock(lock,fcntl.LOCK_EX)
entries = json.loads((config/"catalog.json").read_bytes())

def sha(p):
    h=hashlib.sha256()
    with p.open("rb") as stream:
        for chunk in iter(lambda:stream.read(1024*1024),b""):
            h.update(chunk)
    return h.hexdigest()

def write_atomic(path,data):
    path.parent.mkdir(parents=True,exist_ok=True)
    tmp=path.with_name("."+path.name+".next")
    tmp.write_bytes(data)
    tmp.chmod(0o644)
    tmp.replace(path)

artifacts = {}
def require_blob(rel, digest, size):
    assert re.fullmatch("[0-9a-f]{64}", digest) and size > 0
    if rel in artifacts:
        assert artifacts[rel] == (digest, size)
        return
    p = public / rel
    if not p.exists():
        p = web / rel
    assert p.stat().st_size == size and sha(p) == digest, rel
    artifacts[rel] = (digest, size)

for entry in entries:
    verify_chain(entry,public/"blocks")
    for part in entry["block"]["parts"]:
        require_blob(part["hash"] + ".tar.gz", part["hash"], part["size"])
        if "zstd" in part:
            z = part["zstd"]
            require_blob(z["hash"] + ".tar.zst", z["hash"], z["size"])
    if "launcher" in entry:
        target = entry["launcher"]
        assert target["appid"] == "8001779591038452" and re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", target["version"])
        family = target.get("abi", "falcon-aarch64-glibc")
        assert re.fullmatch(r"[a-z0-9][a-z0-9.-]{0,63}", family)
        name = target["appid"] + "." + target["version"].replace(".", "_") + ".amr"
        rel = name if family == "falcon-aarch64-glibc" else f"launchers/{family}/{name}"
        require_blob(rel, target["hash"], target["size"])
if (state/"catalog.json").exists():
    for old in json.loads((state/"catalog.json").read_bytes()):
        new=next(e for e in entries if e["block"]["profile"]==old["block"]["profile"])
        if new["hash"]!=old["hash"]:
            assert new["block"]["previous"]==old["hash"]
for p in public.rglob("*"):
    if not p.is_file() or p.name == "denial-rk3562-packaging-source.zip":
        continue
    dst=web/p.relative_to(public)
    dst.parent.mkdir(parents=True,exist_ok=True)
    if dst.exists():
        assert sha(dst)==sha(p),dst
    else:
        p.chmod(0o644)
        os.link(p,dst)
version=sha(config/"server.py")
release=app/version
release.mkdir(parents=True,exist_ok=True)
write_atomic(release/"server.py",(config/"server.py").read_bytes())
next_link=app/".current.next"
next_link.unlink(missing_ok=True)
next_link.symlink_to(release)
next_link.replace(app/"current")
write_atomic(state/"catalog.json",(config/"catalog.json").read_bytes())
write_atomic(Path("/etc/systemd/system/denial-catalog.service"),(config/"denial-catalog.service").read_bytes())
subprocess.run(["systemctl","daemon-reload"],check=True)
subprocess.run(["systemctl","enable","denial-catalog"],check=True)
subprocess.run(["systemctl","restart","denial-catalog"],check=True)
import time,urllib.request
from urllib.parse import urlencode
for entry in entries:
    sample = entry["block"]
    query = urlencode({k:sample[k] for k in ("arch","compatible","protocol","kernel")})
    for attempt in range(20):
        try:
            with urllib.request.urlopen("http://127.0.0.1:18643/denial/v1/resolve?"+query, timeout=2) as resp:
                assert json.load(resp)["hash"] == entry["hash"]
            break
        except OSError:
            if attempt == 19: raise
            time.sleep(.25)
fragment=(config/"nginx.conf").read_text()
if args.role=="controller":
    path=Path("/etc/nginx/cloudbrowser-integrations/denial-distribution.conf")
else:
    path=Path("/etc/nginx/conf.d/denial-distribution.conf")
    cert,key=("/etc/cloudbrowser/nat-tls/server.pem","/etc/cloudbrowser/nat-tls/server.key") if args.role=="nat" else ("/etc/cloudbrowser/ssl/node.crt","/etc/cloudbrowser/ssl/node.key")
    assert Path(cert).exists() and Path(key).exists()
    fragment=f"server {{\n listen 443 ssl;\n server_name denial-mirror.internal;\n ssl_certificate {cert};\n ssl_certificate_key {key};\n"+fragment+"\n location / { return 404; }\n}\n"
old=path.read_bytes() if path.exists() else None
write_atomic(path,fragment.encode())
try:
    subprocess.run(["nginx","-t"],check=True)
    subprocess.run(["systemctl","reload","nginx"],check=True)
except Exception:
    if old is None:path.unlink()
    else:write_atomic(path,old)
    raise
print("Active",args.role,entries[0]["hash"],flush=True)
