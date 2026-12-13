"""Install the built release on Linux using local transport and QEMU in place of pen hardware."""
import hashlib
import json
import os
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
check_app_center = "--app-center" in sys.argv
if check_app_center:
    sys.argv.remove("--app-center")
out = Path(sys.argv[1]).resolve()
entry = json.loads((out/"release.json").read_bytes())
gpu = next(p["name"][4:] for p in entry["parts"] if p["name"].startswith("gpu-"))
prepare = root / f"catalog/prepare-{gpu}.sh"


def check_pipewire(release):
    if not (release / "pipewire-runtime.sh").is_file():
        return
    audio = release / "bluetooth-audio"
    for name in ("pipewire", "wireplumber", "wpctl", "mpris-proxy"):
        assert os.access(audio / "bin" / name, os.X_OK), name
    for name in ("libspa-bluez5.so", "libspa-codec-bluez5-aac.so", "libspa-codec-bluez5-ldac.so"):
        assert (audio / "lib/spa-0.2/bluez5" / name).read_bytes()[:4] == b"\x7fELF", name
    qemu = root.parent / "downloads/qemu-host/usr/bin/qemu-aarch64"
    system = release / "runtime/system/usr/lib/aarch64-linux-gnu"
    for name in ("pipewire", "wireplumber"):
        subprocess.run([qemu, system / "ld-linux-aarch64.so.1", "--library-path",
                        f"{audio / 'lib'}:{system}", audio / "bin" / name, "--version"], check=True)
    assert b'PipeWire Bluetooth active' in (release / "pipewire-runtime.sh").read_bytes()
    print("PASS: installed PipeWire/WirePlumber ARM64 programs and AAC/LDAC plugins", flush=True)


with tempfile.TemporaryDirectory() as temp:
    base = Path(temp)
    device=base/"installed"
    assets=base/"assets"
    legacy=base/"legacy"
    for path in (device,assets,legacy/"config"):path.mkdir(parents=True)
    (legacy/"config/test").write_text("keep")
    (assets/"install-profile.conf").write_text("DENIAL_INSTALL_ROOT="+str(device)+"\n")
    (assets/"launcher-version").write_text("0.1.29")
    (assets/"profiles.json").write_text(json.dumps([entry]))
    assert not (legacy/"gpu-runtime").exists()
    (base/"compatible").write_bytes(entry["compatible"].encode()+b"\0")
    # Use a real root-isolate probe with the just-installed runtime, loader and AOT.
    qemu=shlex.quote(str(root.parent/"downloads/qemu-host/usr/bin/qemu-aarch64"))
    sys.path.insert(0, str(root/"catalog"))
    from profile_catalog import load_catalog, device_files
    device_files(load_catalog()[0][entry["profile"]], base)
    probe_profile = base/"device-profile.sh"
    probe_profile.write_text(probe_profile.read_text().replace("/proc/device-tree/compatible",str(base/"compatible")))
    (base/"hardware-probe").write_text(prepare.read_text().replace('"$release/device-profile.sh"',shlex.quote(str(probe_profile))).replace('timeout -k 2 45 "$libs/ld-linux','timeout -k 2 45 '+qemu+' "$libs/ld-linux'))
    stock_enabled = any(app["part"] == "stock-miniapp" for app in entry.get("apps", []))
    if stock_enabled:
        # Exercise the actual preflight with a synthetic firmware tree.
        check = base / "check-stock"
        firmware = base / "firmware"
        firmware.mkdir()
        for name, target in (("hyn_ts", "event4"), ("adc-keys", "event2")):
            (firmware / target).touch()
            (firmware / name).symlink_to(target)
        (firmware / "miniapp").touch(mode=0o755)
        (firmware / "libfalcon.so").write_bytes(b"fixture")
        launch = (root / "apps/stock-miniapp/launch.sh").read_text()
        import re
        check.write_text(re.sub(r"[0-9a-f]{64}", hashlib.sha256(b"fixture").hexdigest(), launch)
                         .replace("/proc/device-tree/compatible", str(base/"compatible"))
                         .replace("/dev/input/by-path/", str(firmware)+"/")
                         .replace("/dev/input/", str(firmware)+"/")
                         .replace("/usr/lib/libfalcon.so", str(firmware/"libfalcon.so"))
                         .replace("/usr/bin/miniapp", str(firmware/"miniapp"))
                         .replace("/oem/YoudaoDictPen/output", str(firmware)))
        probe = base / "hardware-probe"
        probe.write_text(probe.read_text().replace('"$release/$stock" --check', 'sh '+shlex.quote(str(check))+' --check'))
    uname=base/"uname"
    uname.write_text('#!/bin/sh\ncase "$1" in -m) echo aarch64;; -r) echo 5.10.160;; -v) echo '+shlex.quote(entry.get("kernelBuild","test"))+';; esac\n');uname.chmod(0o755)
    entry.update(sequence=1,previous="0"*64)
    manifest=base/"fixture.json";raw=json.dumps(entry,sort_keys=True,separators=(",",":")).encode()
    envelope=dict(hash=hashlib.sha256(raw).hexdigest(),block=entry,mirrors=[dict(url="https://example.invalid/files",pin="")])
    manifest.write_text(json.dumps(envelope,sort_keys=True,separators=(",",":")))
    planner=base/"fetch-host"
    host_source = base / "main.go"
    host_source.write_text((root / "amr/downloader/main.go").read_text().replace(
        '"/proc/device-tree/compatible"', json.dumps(str(base / "compatible"))))
    diagnostics = base / "diagnostics.go"
    shutil.copyfile(root / "amr/downloader/diagnostics.go", diagnostics)
    shutil.copyfile(root / "amr/downloader/assist.go", base / "assist.go")
    management = base / "management.go"
    shutil.copyfile(root / "amr/downloader/management.go", management)
    subprocess.run([os.environ.get("GO","go"),"build","-o",str(planner),str(host_source),str(diagnostics),str(management),str(base / "assist.go")],check=True)
    helper=assets/"denial-fetch"
    helper.write_text("""#!/usr/bin/env python3
import json,sys,shutil,hashlib,os,subprocess
from pathlib import Path
a=sys.argv
if a[1]=='resolve':
 subprocess.run([os.environ['TEST_PLANNER'],'match',os.environ['TEST_MANIFEST']],check=True)
 shutil.copyfile(os.environ['TEST_MANIFEST'],a[2])
elif a[1]=='fetch':
 parts=json.loads(Path(a[2]).read_bytes())['block']['parts']
 p=next(p for p in parts if p['name']==a[3])
 if os.environ.get('TEST_ZSTD') and p.get('zstd') and os.environ.get('DENIAL_ACCEPT_ZSTD'):
  z=p['zstd']
  shutil.copyfile(Path(os.environ['TEST_DIST'])/(z['hash']+'.tar.zst'),a[4]+'.zst')
  print('zstd')
  sys.exit(0)
 src=Path(os.environ['TEST_DIST'])/(p['hash']+'.tar.gz')
 shutil.copyfile(src,a[4])
 with open(a[4],'rb') as f:assert hashlib.file_digest(f,'sha256').hexdigest()==p['hash']
elif a[1]=='unpack-zstd':os.execv(os.environ['TEST_ZSTD'],[os.environ['TEST_ZSTD']]+a[1:])
else:os.execv(os.environ['TEST_PLANNER'],[os.environ['TEST_PLANNER']]+a[1:])
""")
    def with_hardware_probe(installer):
        for name in ("tree","current","previous"):
            installer=installer.replace(f'sh "${name}/prepare-device.sh"', 'sh '+shlex.quote(str(base/"hardware-probe")))
        return installer

    script=base/"install.sh"
    installer=with_hardware_probe((root/"amr/install-online.sh").read_text())
    script.write_text(installer)
    env=dict(os.environ,PATH=str(base)+":"+os.environ["PATH"],TEST_MANIFEST=str(manifest),TEST_DIST=str(out),TEST_PLANNER=str(planner))
    cmd=["bash",str(script),str(assets),str(device),"install",str(legacy)]
    status_cmd = [*cmd[:-2], "status", str(legacy)]
    subprocess.run(status_cmd, check=True, env=env)
    status = json.loads((device / "manager-status.json").read_bytes())
    assert (status["state"], status["profile"], status["launcher"]) == ("missing", entry["profile"], "0.1.29")
    subprocess.run([*cmd[:-2], "apps", str(legacy)], check=True, env=env)
    assert [app["id"] for app in json.loads((device / "available-apps.json").read_bytes())] == [
        app["part"] for app in entry.get("apps", [])]
    # Older releases predate the apps field. A newer profile can explicitly have no apps.
    for explicit in (False, True):
        cached_block = dict(entry)
        if explicit:
            cached_block["apps"] = []
        else:
            cached_block.pop("apps", None)
        encoded = json.dumps(cached_block,sort_keys=True,separators=(",",":")).encode()
        cache_file = device / "browse-catalog.json"
        cache_file.write_text(json.dumps(dict(envelope,block=cached_block,hash=hashlib.sha256(encoded).hexdigest()),
                                         sort_keys=True,separators=(",",":")))
        subprocess.run([*cmd[:-2], "apps", str(legacy)], check=True, env=env)
        rows = json.loads((device / "available-apps.json").read_bytes())
        assert [row["id"] for row in rows] == ([] if explicit else [app["part"] for app in entry.get("apps", [])])
        cache_file.unlink()
    if check_app_center:
        proxy = assets / "install-online.sh"
        proxy.write_text("#!/bin/sh\nexec /bin/bash " + shlex.quote(str(script)) + ' "$@"\n')
        framework = ["sh", str(root / "amr/framework-launcher.sh"), str(assets), str(device)]
        assert subprocess.run([*framework, "apps", str(legacy)], env=env).returncode != 0
        assert subprocess.run([*framework, "install", str(legacy), "localsend"], env=env).returncode != 0
        subprocess.run([*framework, "install", str(legacy)], env=env, check=True)
    else:
        subprocess.run(cmd,check=True,env=env)
    release=(device/"current").resolve()
    subprocess.run(status_cmd, check=True, env=env)
    status = json.loads((device / "manager-status.json").read_bytes())
    assert (status["state"], status["version"]) == ("installed", entry["version"])
    checked = subprocess.run([*cmd[:-2], "update", str(legacy)], check=True, env=env, capture_output=True, text=True)
    assert "均为最新版本" in checked.stdout and (device/"current").resolve() == release
    (base/"compatible").write_bytes(b"test,unmatched-board\0")
    subprocess.run(status_cmd, check=True, env=env)
    assert json.loads((device / "manager-status.json").read_bytes())["state"] == "repair"
    assert subprocess.run([*cmd[:-2], "desktop", str(legacy)], env=env).returncode != 0
    assert (device/"current").resolve() == release
    (base/"compatible").write_bytes(entry["compatible"].encode()+b"\0")
    if (release/"device-profile.sh").exists():
        assert (release/"prepare-device.sh").read_bytes() == prepare.read_bytes()
        subprocess.run(["sha256sum", "--quiet", "-c", "files.sha256"], cwd=release, check=True)
        assert not (release/"desktop-apps/usr/lib/aarch64-linux-gnu/libvulkan_radeon.so").exists()
        assert (release/"desktop-apps/usr/lib/aarch64-linux-gnu/libvulkan_lvp.so").is_file()
    assert not (device/"gpu-runtime").exists()
    driver = release/("gpu-y02" if gpu == "y02" else "gpu-runtime/gpu")
    assert (driver/"mali/lib/libmali.so.1").is_file()
    assert (driver/"modules/5.10.160/bifrost_kbase.ko").is_file()
    assert (device/"config/test").read_text()=="keep"
    check_pipewire(release)
    if entry.get("apps"):
        optional_components = [p for p in entry["parts"] if p.get("component")]
        def cached(part):
            return (device/"packages"/(part["name"]+"-"+part["hash"])/"ready").is_file()
        assert not any(cached(part) for part in optional_components)
        assert not (release/"desktop-apps/opt/piliplus/piliplus").exists()
        assert not (release/"desktop-apps/opt/localsend_app/localsend_app").exists()
        apps_cmd=cmd.copy()
        apps_cmd[-2]="apps"
        subprocess.run(apps_cmd,check=True,env=env)
        assert all(not a["installed"] for a in json.loads((device/"available-apps.json").read_bytes()))
        assert subprocess.run(cmd+["unknown"],env=env).returncode!=0
        assert (device/"current").resolve()==release
        if check_app_center:
            # No optional component has been installed. Exercise the shipped bridge
            # with the same transport and firmware fixtures as the Falcon entry.
            shipped = release / "app-center"
            assert (shipped / "denial-fetch").read_bytes()[:4] == b"\x7fELF"
            assert all(os.access(shipped / f, os.X_OK) for f in ("bridge.sh", "install-online.sh", "denial-fetch"))
            assert b"org.denialwm.PenAppCenter" in (release / "denial-shell-aot.so").read_bytes()
            kit = base / "session/app-center"
            shutil.copytree(shipped, kit)
            (kit.parent / "desktop-runtime.sh").symlink_to(release / "desktop-runtime.sh")
            center_installer = kit / "install-online.sh"
            center_installer.write_text(with_hardware_probe(center_installer.read_text()).replace("#!/bin/sh", "#!/bin/bash", 1))
            shutil.copyfile(assets / "install-profile.conf", kit / "install-profile.conf")
            shutil.copyfile(helper, kit / "denial-fetch")
            run_dir = base / "session/run"
            launch_bin = run_dir / "denial-bin"
            launch_bin.mkdir(parents=True)
            # As in the running desktop, the wrapper exists before LocalSend does.
            (launch_bin / "localsend_app").symlink_to(release / "desktop-app.sh")
            app_dir = device / "data/applications"
            app_dir.mkdir(parents=True, exist_ok=True)
            pen_env = dict(env, XDG_RUNTIME_DIR=str(run_dir), XDG_DATA_HOME=str(device / "data"))

            def center(*args, ok=True, offline=False):
                environment = dict(pen_env, TEST_MANIFEST=str(base / "offline")) if offline else pen_env
                result = subprocess.run([kit / "bridge.sh", *args], env=environment,
                                        capture_output=True, text=True)
                assert (result.returncode == 0) == ok, (args, result.stdout, result.stderr)
                return result.stdout

            def center_rows(action):
                return json.loads(next(line.removeprefix("DENIAL_APPS ") for line in center(action).splitlines()
                                       if line.startswith("DENIAL_APPS ")))

            assert not any(row["installed"] for row in center_rows("list"))
            assert {r["id"] for r in center_rows("refresh")} == {app["part"] for app in entry["apps"]}
            center("install", "outside-catalog", ok=False)
            center("install", "https://example.invalid/app", ok=False)
            center("remove", "app-center", ok=False)
            center("open", "localsend", ok=False)
            assert (device / "current").resolve() == release
            output = center("install", "localsend")
            assert "DENIAL_TASK " in output and (app_dir / "localsend_app.desktop").is_file()
            assert [r["id"] for r in center_rows("list") if r["installed"]] == ["localsend"]
            assert center("open", "localsend").strip() == f"DENIAL_OPEN\tlocalsend_app.desktop\t{launch_bin}/localsend_app"
            withdrawn = dict(entry, apps=[a for a in entry["apps"] if a["part"] != "localsend"])
            encoded = json.dumps(withdrawn, sort_keys=True, separators=(",", ":")).encode()
            (device / "browse-catalog.json").write_text(json.dumps(
                dict(envelope, block=withdrawn, hash=hashlib.sha256(encoded).hexdigest()),
                sort_keys=True, separators=(",", ":")))
            old_app = next(row for row in center_rows("list") if row["id"] == "localsend")
            assert old_app["installed"] and not old_app["listed"]
            center("refresh")
            center("update", "localsend")
            center("remove", "localsend", offline=True)
            assert not (app_dir / "localsend_app.desktop").exists()
            assert (device / "current/app-center/bridge.sh").exists()
            center("open", "localsend", ok=False)
            center("install", "localsend")
            print("PASS: built-in App Center, server catalog, live desktop entry, offline removal and reinstall", flush=True)
        else:
            subprocess.run(cmd+["localsend"],check=True,env=env)
        release=(device/"current").resolve()
        assert (release/"desktop-apps/opt/localsend_app/localsend_app").exists()
        assert not (release/"desktop-apps/opt/piliplus/piliplus").exists()
        if check_app_center:
            damaged = release / "run-denial.sh"
            original = damaged.read_bytes()
            damaged.unlink()
            damaged.write_bytes(b"damaged")
            codec = release / "bluetooth-audio/lib/spa-0.2/bluez5/libspa-codec-bluez5-aac.so"
            original_codec = codec.read_bytes() if codec.is_file() else None
            if original_codec is not None:
                codec.unlink()
                codec.write_bytes(b"damaged codec")
            setting = device / "config/test"
            subprocess.run([*framework, "repair", str(legacy)], check=True,
                           env=dict(env, TEST_MANIFEST=str(base / "offline")))
            release = (device / "current").resolve()
            assert (release / "run-denial.sh").read_bytes() == original
            if original_codec is not None:
                assert (release / codec.relative_to(damaged.parent)).read_bytes() == original_codec
            assert (release / "desktop-apps/opt/localsend_app/localsend_app").is_file() and setting.read_text() == "keep"
            print("PASS: framework repair recovered a damaged file offline and retained the installed application", flush=True)
        if any(app["part"] == "yeteasemusic" for app in entry["apps"]):
            assert not cached(next(p for p in optional_components if p["name"] == "mpv-2"))
            if check_app_center:
                center("install", "yeteasemusic")
            else:
                subprocess.run(cmd+["yeteasemusic"],check=True,env=env)
            release=(device/"current").resolve()
            for rel in ("lib/libflutter_linux_gtk.so", "data/icudtl.dat"):
                assert (release/"desktop-apps/opt/yeteasemusic"/rel).samefile(
                    release/"desktop-apps/opt/localsend_app"/rel)
            assert not (release/"desktop-apps/opt/piliplus/piliplus").exists()
            music = release/"desktop-apps/opt/yeteasemusic"
            for kind in ("pcm", "ctl", "conf"):
                assert (music/"alsa-lib"/f"libasound_module_{kind}_pulse.so").is_file()
        if any(app["part"] == "fluffychat" for app in entry["apps"]):
            if check_app_center:
                center("install", "fluffychat")
            else:
                subprocess.run(cmd + ["fluffychat"], check=True, env=env)
            release = (device / "current").resolve()
            desktop = release / "desktop-apps"
            wrapper = desktop / "bin/denial-app-fluffychat"
            chat = desktop / "opt/fluffychat"
            assert wrapper.resolve(strict=True) == release / "desktop-app.sh"
            assert (chat / "lib/libflutter_linux_gtk.so").samefile(
                release / "components/flutter-gtk-3.47.9/lib/libflutter_linux_gtk.so")
            for binary in ("fluffychat", "bin/ffmpeg", "bin/parecord", "bin/start-keyring"):
                assert os.access(chat / binary, os.X_OK)
            assert (desktop / "usr/share/applications/fluffychat.desktop").is_file()
            if check_app_center:
                assert center("open", "fluffychat").strip() == f"DENIAL_OPEN\tfluffychat.desktop\t{wrapper}"
        if any(app["part"] == "epiphany" for app in entry["apps"]):
            if check_app_center:
                center("install", "epiphany")
            else:
                subprocess.run(cmd + ["epiphany"], check=True, env=env)
            release = (device / "current").resolve()
            browser = release / "desktop-apps/opt/epiphany"
            assert os.access(browser / "launch", os.X_OK)
            assert os.access(release / "desktop-apps/bin/denial-app-epiphany", os.X_OK)
            assert not (release / "desktop-apps/bin/denial-app-epiphany").is_symlink()
            assert (browser / "gtk-egl/libEGL.so.1").read_bytes() == (browser / "gtk-egl/libwayland-egl.so.1").read_bytes()
            assert (browser / "web-egl/libEGL.so.1").is_file()
            assert (release / "desktop-apps/usr/share/applications/epiphany.desktop").is_file()
            if check_app_center:
                browser_data = device / "data/epiphany/test-setting"
                browser_data.parent.mkdir(parents=True, exist_ok=True)
                browser_data.write_text("keep")
                center("remove", "epiphany", offline=True)
                current = (device / "current").resolve()
                assert not (current / "desktop-apps/opt/epiphany/launch").exists()
                assert (current / "pipewire-runtime.sh").is_file()
                assert browser_data.read_text() == "keep"
                center("install", "epiphany")
                assert browser_data.read_text() == "keep"
                release = (device / "current").resolve()
            print("PASS: separately installed browser, private EGL bridges and independent launcher", flush=True)
        if stock_enabled:
            if check_app_center:
                previous = (device / "current").resolve()
                (firmware / "libfalcon.so").write_bytes(b"wrong")
                assert "Orange V10" in center("install", "stock-miniapp", ok=False)
                assert (device / "current").resolve() == previous
                (firmware / "libfalcon.so").write_bytes(b"fixture")
                center("install", "stock-miniapp")
                desktop = (device / "current").resolve() / "desktop-apps"
                assert center("open", "stock-miniapp").strip() == f"DENIAL_OPEN\tstock-miniapp.desktop\t{desktop}/bin/denial-app-stock-miniapp"
                assert (desktop / "usr/share/applications/stock-miniapp.desktop").exists()
                assert (desktop / "opt/stock-miniapp/launch.sh").read_bytes() == (root / "apps/stock-miniapp/launch.sh").read_bytes()
                center("remove", "stock-miniapp", offline=True)
                assert not (device / "current/desktop-apps/opt/stock-miniapp").exists()
                center("open", "stock-miniapp", ok=False)
                center("install", "stock-miniapp")
                print("PASS: stock firmware rejection, install, launch command, offline removal and reinstall", flush=True)
            else:
                subprocess.run(cmd+["stock-miniapp"],check=True,env=env)
        if check_app_center:
            center("install", "piliplus")
        else:
            subprocess.run(cmd+["piliplus"],check=True,env=env)
        release=(device/"current").resolve()
        if optional_components:
            assert all(cached(part) for part in optional_components)
            pili = release/"desktop-apps/opt/piliplus"
            for rel in ("lib/libwebkit2gtk-4.1.so.0", "lib/libmpv.so.2",
                        "lib/libflutter_linux_gtk.so", "rk-codecs/libavcodec.so.59",
                        "webkit2gtk-4.1/WebKitWebProcess"):
                assert (pili/rel).is_symlink() and (pili/rel).resolve(strict=True).is_relative_to(release/"components")
        subprocess.run(apps_cmd,check=True,env=env)
        assert all(a["installed"] for a in json.loads((device/"available-apps.json").read_bytes()))
    if entry.get("apps"):
        assert (release/"desktop-apps/opt/piliplus/piliplus").stat().st_mode&0o100
        assert (release/"desktop-apps/opt/localsend_app/localsend_app").exists()
    a=release/"runtime/system/usr/lib/aarch64-linux-gnu/libLLVM-15.so.1"
    b=release/"desktop-apps/usr/lib/aarch64-linux-gnu/libLLVM-15.so.1"
    assert a.samefile(b)
    assert not any((device/"downloads").iterdir())
    subprocess.run(cmd,check=True,env=env)
    assert (device/"current").resolve()==release
    if entry.get("apps"):
        remove_cmd = cmd.copy()
        remove_cmd[-2] = "remove"
        user_file = device / "data/piliplus/settings.json"
        user_file.parent.mkdir(parents=True, exist_ok=True)
        user_file.write_text("keep")
        subprocess.run(remove_cmd + ["piliplus"], check=True, env=env)
        current = (device / "current").resolve()
        assert not (current / "desktop-apps/opt/piliplus/piliplus").exists()
        assert (current / "desktop-apps/opt/localsend_app/localsend_app").exists()
        assert user_file.read_text() == "keep"
        assert (release / "desktop-apps/opt/piliplus/piliplus").exists()
        assert subprocess.run(remove_cmd + ["localsend,unknown"], env=env).returncode != 0
        assert (device / "current").resolve() == current
        subprocess.run(cmd + ["piliplus"], check=True, env=env)
        assert (device / "current").resolve() == release
        assert (device / "current/desktop-apps/opt/piliplus/piliplus").exists()
        assert user_file.read_text() == "keep"
    subprocess.run(["du","-sk",str(device)],check=True)
    if len(sys.argv) > 2:
        upgrade_dir = Path(sys.argv[2]).resolve()
        upgrade = json.loads((upgrade_dir / "release.json").read_bytes())
        assert upgrade["profile"] == entry["profile"] and upgrade["version"] != entry["version"]
        upgrade.update(sequence=2, previous=envelope["hash"])
        encoded = json.dumps(upgrade, sort_keys=True, separators=(",", ":")).encode()
        manifest.write_text(json.dumps(dict(envelope, block=upgrade, hash=hashlib.sha256(encoded).hexdigest()),
                                       sort_keys=True, separators=(",", ":")))
        env["TEST_DIST"] = str(upgrade_dir)
        subprocess.run(cmd, check=True, env=env)
        subprocess.run(status_cmd, check=True, env=env)
        current = (device / "current").resolve()
        assert current != release and release.exists()
        assert json.loads((device / "manager-status.json").read_bytes())["version"] == upgrade["version"]
        check_pipewire(current)
        assert all((current / app["executable"]).is_file() for app in entry.get("apps", []))
        if entry.get("apps"):
            assert user_file.read_text() == "keep"
        print(f"PASS: {entry['version']} -> {upgrade['version']} with existing apps and settings")
    print("PASS: simulated install, QEMU AOT, shared inode and GPU archive checks")
    if entry.get("apps"):
        print("PASS: optional apps, removal, reinstall and retained user data")
