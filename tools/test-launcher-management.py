"""Exercise launcher scripts against an isolated installation; never use device data."""
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

repo = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="denial-launcher-test-") as temporary:
    base = Path(temporary)
    device, assets, legacy = (base / name for name in ("installed", "assets", "legacy"))
    for path in (device, assets, legacy):
        path.mkdir()
    (assets / "install-profile.conf").write_text(f"DENIAL_INSTALL_ROOT={device}\n")
    (assets / "launcher-version").write_text("0.1.35")
    (assets / "launcher-abi").write_text("falcon-aarch64-glibc")
    (assets / "install-online.sh").write_text('#!/bin/sh\nexec /bin/bash ' + str(repo / "amr/install-online.sh") + ' "$@"\n')
    (base / "compatible").write_bytes(b"rockchip,rk3562-orange-v10\0")
    uname = base / "uname"
    uname.write_text('#!/bin/sh\ncase "$1" in -m) echo aarch64;; -r) echo 5.10.160;; esac\n')
    uname.chmod(0o700)
    # Match the Orange BusyBox option set even when the host has util-linux.
    flock = base / "flock"
    flock.write_text('#!/bin/sh\ncase "$1" in -w*) exit 1;; esac\nexec ' + shutil.which("flock") + ' "$@"\n')
    flock.chmod(0o700)
    sources = []
    for name in ("main.go", "diagnostics.go", "management.go", "assist.go"):
        path = base / name
        path.write_text((repo / "amr/downloader" / name).read_text().replace(
            '"/proc/device-tree/compatible"', json.dumps(str(base / "compatible"))))
        sources.append(str(path))
    planner = base / "planner"
    subprocess.run([os.environ.get("GO", "go"), "build", "-o", str(planner), *sources], check=True)
    helper = assets / "denial-fetch"
    helper.write_text('''#!/usr/bin/env python3
import os, shutil, sys
if sys.argv[1] == "resolve":
    if os.environ.get("TEST_OFFLINE") == "1": sys.exit(1)
    shutil.copyfile(os.environ["TEST_CATALOG"], sys.argv[2])
else:
    os.execv(os.environ["TEST_PLANNER"], [os.environ["TEST_PLANNER"]] + sys.argv[1:])
''')
    profile = {"profile": "rk3562-orange-v10", "arch": "aarch64", "kernel": "5.10.160",
               "compatible": "rockchip,rk3562-orange-v10", "version": "0.1.48", "protocol": 1,
               "sequence": 1, "previous": "0" * 64,
               "parts": [{"name": name, "size": 10, "hash": "1" * 64} for name in ("shared", "program")]}
    raw = json.dumps(profile, sort_keys=True, separators=(",", ":")).encode()
    notes = json.loads((repo / "catalog/changelog.json").read_bytes())
    envelope = {"hash": hashlib.sha256(raw).hexdigest(), "block": profile, "changelog": notes,
                "mirrors": [{"url": "https://example.invalid/files", "pin": ""}],
                "launcher": {"appid": "8001779591038452", "version": "0.1.35", "hash": "2" * 64, "size": 100}}
    catalog = base / "catalog.json"
    catalog.write_text(json.dumps(envelope, sort_keys=True, separators=(",", ":")))
    (assets / "profiles.json").write_text(json.dumps([profile]))
    env = dict(os.environ, PATH=str(base) + ":" + os.environ["PATH"], TEST_CATALOG=str(catalog), TEST_PLANNER=str(planner))

    def run(mode, *, success=True, offline=False):
        result = subprocess.run(["sh", str(repo / "amr/framework-launcher.sh"), str(assets), str(device), mode, str(legacy)],
                                env=dict(env, TEST_OFFLINE=str(int(offline))), capture_output=True, text=True)
        assert (result.returncode == 0) == success, (mode, result.stdout, result.stderr)
        return result

    def status():
        run("status")
        return json.loads((device / "manager-status.json").read_bytes())

    def install_fixture():
        release = device / "releases/fixture"
        release.mkdir(parents=True)
        for name in ("run-denial.sh", "display-session"):
            script = release / name
            script.write_text('#!/bin/sh\necho "fixture desktop"\n')
            script.chmod(0o700)
        shutil.copyfile(catalog, release / "catalog.json")
        (device / "current").symlink_to(release)
        return release

    assert status()["state"] == "missing"
    release = install_fixture()
    data = device / "data/settings.json"
    data.parent.mkdir()
    data.write_text("keep")
    assert status()["state"] == "installed"
    for removed in ("report", "assist-local"):
        assert run(removed, success=False).returncode == 2
    run("check")
    assert json.loads((device / "manager-details.json").read_bytes()) == {"message": "已是最新版本"}
    for framework, launcher in [(True, False), (False, True), (True, True)]:
        newer = json.loads(catalog.read_bytes())
        if framework:
            newer["block"]["version"] = "0.1.49"
            newer["hash"] = hashlib.sha256(json.dumps(newer["block"], sort_keys=True, separators=(",", ":")).encode()).hexdigest()
        if launcher:
            newer["launcher"]["version"] = "0.1.36"
        catalog.write_text(json.dumps(newer, sort_keys=True, separators=(",", ":")))
        run("check")
        info = json.loads((device / "manager-details.json").read_bytes())
        assert info.get("framework") == ("0.1.49" if framework else None)
        assert info.get("launcher") == ("0.1.36" if launcher else None)
        shutil.copyfile(release / "catalog.json", catalog)
    (release / "installed.parts").write_text("".join(f"{p['name']} {p['hash']} {p['size']}\n" for p in profile["parts"]))
    (device / ".migration-complete").touch()
    assert "最新" in run("update").stdout
    run("update", success=False, offline=True)
    assert data.read_text() == "keep"
    # An app-center switch still needs the old tree until the desktop exits.
    # The next launcher status can retire it, preserving shared hard links.
    release.rename(device / "releases" / ("online-" + envelope["hash"]))
    (device / "current").unlink()
    release = device / "releases" / ("online-" + envelope["hash"])
    (device / "current").symlink_to(release)
    (release / "installation.sha256").write_text("fixture\n")
    old = release.with_name(release.name + "-" + "3" * 64 + ".old123")
    shutil.copytree(release, old)
    shared = device / "packages" / ("shared-" + "1" * 64)
    shared.mkdir()
    (shared / "payload").write_text("same inode")
    os.link(shared / "payload", old / "payload")
    os.link(shared / "payload", release / "payload")
    prior = json.loads(catalog.read_bytes())
    prior["block"]["parts"][1]["hash"] = "4" * 64
    prior["hash"] = hashlib.sha256(json.dumps(prior["block"], sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    previous = release.with_name("online-" + prior["hash"])
    shutil.copytree(release, previous)
    (previous / "catalog.json").write_text(json.dumps(prior, sort_keys=True, separators=(",", ":")))
    (previous / "installed.parts").write_text("".join(f"{p['name']} {p['hash']} {p['size']}\n" for p in prior["block"]["parts"]))
    obsolete = device / "packages" / ("program-" + "4" * 64)
    obsolete.mkdir()
    (obsolete / "ready").touch()
    external = base / "untouched"
    external.mkdir()
    (external / "notes").write_text("private")
    (old / "link").symlink_to(external)
    alias = release.with_name("online-" + "f" * 64)
    alias.symlink_to(external)
    custom = release.with_name("local-custom")
    custom.mkdir()
    parts = (release / "installed.parts").read_bytes()
    (release / "installed.parts").write_text("incomplete")
    status()
    assert old.exists() and previous.exists() and obsolete.exists()
    (release / "installed.parts").write_bytes(parts)
    env["DENIAL_CENTER_LIST"] = "1"
    status()
    assert old.exists() and previous.exists()
    del env["DENIAL_CENTER_LIST"]
    assert status()["state"] == "installed"
    assert not old.exists() and not previous.exists() and not obsolete.exists()
    assert (release / "payload").samefile(shared / "payload")
    assert (alias / "notes").read_text() == "private" and custom.exists() and data.read_text() == "keep"
    print("PASS: deferred old release cleanup, incomplete selection, cache reuse, symlinks and personal files")
    run("storage")
    space = json.loads((device / "manager-details.json").read_bytes())
    assert space["used"] > space["reclaimable"] > 0 and space["available"] > 0
    run("history")
    assert json.loads((device / "manager-details.json").read_bytes())["changelog"] == notes
    run("history", offline=True)
    assert json.loads((device / "manager-details.json").read_bytes())["changelog"] == notes
    (device / "manager-catalog.json").unlink()
    run("history", offline=True)
    assert json.loads((device / "manager-details.json").read_bytes())["changelog"] == []
    assert "最新" in run("launcher").stdout
    run("launcher", success=False, offline=True)
    updates = device / "launcher-updates"
    assert updates.is_dir()
    amr = updates / "8001779591038452.0_1_40.amr"
    amr.write_bytes(b"fixture")
    cli = base / "miniapp_cli"
    cli.write_text("""#!/bin/sh
case "$1" in
    install) echo '{"ret":0}' ;;
    start) echo "$2 $3" ;;
esac
""")
    cli.chmod(0o700)
    # Speed up timeout tests without changing lock acquisition or retry counts.
    (base / "sleep").write_text("#!/bin/sh\nexit 0\n")
    (base / "sleep").chmod(0o700)
    apply = ["sh", str(repo / "amr/apply-launcher.sh"), str(cli), str(amr)]
    for name, reason in [("install.lock", "另一项任务"), ("launch.lock", "退出桌面")]:
        with (device / name).open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            result = subprocess.run(apply, env=env, capture_output=True, timeout=5)
            assert result.returncode == 75 and reason in (updates / "failed").read_text()
            assert amr.exists() and not (updates / "result.log").exists()
    result = subprocess.run(apply, env=env, capture_output=True, text=True, check=True, timeout=5)
    assert result.stdout.strip() == "8001779591038452 index"
    assert not amr.exists() and not (updates / "failed").exists()
    assist = device / "assist"
    assist.mkdir(mode=0o700)
    with (assist / "lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        assert run("uninstall", success=False).returncode == 75
    (base / "sleep").unlink()
    with (device / "install.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        assert run("uninstall", success=False).returncode == 75
    assert release.exists() and data.read_text() == "keep"
    run("uninstall")
    assert not release.exists() and data.read_text() == "keep" and status()["state"] == "missing"
    install_fixture()
    assert "fixture desktop" in run("desktop", offline=True).stdout and data.read_text() == "keep"
    run("purge")
    assert not data.exists() and (device / ".migration-complete").exists() and status()["state"] == "missing"
    # Execute the actual packaged ARM64 downloader as well as the host fixture.
    package = json.loads((repo/"amr/package.json").read_bytes())
    artifact = repo / "dist" / (package["appid"]+"."+package["version"].replace(".", "_")+".amr")
    with zipfile.ZipFile(artifact) as archive:
        native = base / "fetch-arm64"
        native.write_bytes(archive.read("assets/denial-fetch"))
    native.chmod(0o700)
    qemu = repo.parent / "downloads/qemu-host/usr/bin/qemu-aarch64"
    result = subprocess.run([str(qemu), str(native), "storage", str(device)], check=True, capture_output=True, text=True)
    assert json.loads(result.stdout)["available"] > 0
    subprocess.run([str(qemu), str(native), "snapshot", str(device), "startup"],
                   env=dict(os.environ, DENIAL_LAUNCHER_VERSION=package["version"]),
                   check=True, capture_output=True, text=True, timeout=45)
    local = device/"diagnostics/current.json"
    assert json.loads(local.read_bytes())["launcher"] == [package["version"]]
print("PASS: launcher scripts, online/offline history, current/update failure, locks, retained-data uninstall/reinstall, purge and packaged ARM64 storage")
