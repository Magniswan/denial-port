"""Build Linux packages, preserving file modes and linking identical dependency files."""
import collections
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from part_archive import archive, finish_release, sha, share_blobs

root = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(root / "catalog"))
from profile_catalog import load_catalog, prepare_script, release_header
dist = root / "dist"
version, program_path = sys.argv[1:]
target_release = dist / ("online-" + version)
kb = dist / "keyboard-polish-20261205"
patch = dist / "directory-update-20261205"
media = dist / "pili-media-20261205"

def unpack(archive, folder):
    folder.mkdir(parents=True, exist_ok=True)
    subprocess.run(["tar", "-xf", str(archive), "-C", str(folder)], check=True)

def copy(file, target):
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(file, target)
    target.chmod(0o755 if file.suffix == ".sh" else 0o644)

def split_pili_runtime(parts, bundle):
    # Follow the actual ARM64 DT_NEEDED entries. Keep app plugins and AOT private.
    lib = bundle/"lib"
    groups = {
        "webkitgtk-4.1": [lib/"libwebkit2gtk-4.1.so.0", *(p for p in (bundle/"webkit2gtk-4.1").rglob("*") if p.is_file())],
        "mpv-2": [lib/"libmpv.so.2"],
        "flutter-gtk-3.47.9": [lib/"libflutter_linux_gtk.so"],
        "rk3562-codecs": list((bundle/"rk-codecs").iterdir()),
    }
    consumers = collections.defaultdict(set)
    needed = {}
    for name, roots in groups.items():
        pending = list(roots)
        while pending:
            path = pending.pop()
            if name in consumers[path]:
                continue
            consumers[path].add(name)
            if path not in needed:
                dynamic = subprocess.check_output(["readelf", "-d", path], text=True, env=dict(os.environ, LC_ALL="C"))
                needed[path] = re.findall(r"\(NEEDED\).*?\[(.*?)\]", dynamic)
            for soname in needed[path]:
                candidate = path.parent/soname
                if not candidate.is_file():
                    candidate = lib/soname
                if candidate.is_file():
                    pending.append(candidate)
    common = "linux-arm64-libs"
    requires = {name: set() for name in [common, *groups]}
    for path, users in consumers.items():
        if len(users) == 1:
            owner, = users
        else:
            owner = common
            for name in users:
                requires[name].add(common)
        dest = Path("components")/owner/path.relative_to(bundle)
        target = parts[owner]/dest
        target.parent.mkdir(parents=True, exist_ok=True)
        path.rename(target)
        path.symlink_to(os.path.relpath(dest, path.parent.relative_to(parts["piliplus"])))
    requires["piliplus"] = set(groups)
    return requires

with tempfile.TemporaryDirectory(prefix="denial-distribution-") as tmp, tempfile.TemporaryDirectory(dir=dist) as output_tmp:
    stage = Path(tmp)
    out = Path(output_tmp) / "release"
    out.mkdir()
    parts = {n:stage/n/"tree" for n in ("shared","runtime","desktop","linux-arm64-libs","webkitgtk-4.1","mpv-2","flutter-gtk-3.47.9","rk3562-codecs","localsend","piliplus","yeteasemusic","gpu-orange","program")}
    for folder in parts.values():
        folder.mkdir(parents=True)
    unpack(dist/"denial-rk3562-arm64-probe.tar.gz", parts["runtime"])
    subprocess.run(["sh", root/"tools/stage-emoji-font.sh", parts["runtime"]], check=True)
    unpack(dist/"denial-desktop-apps-arm64.tar.gz", parts["desktop"])
    desktop = parts["desktop"]/"desktop-apps"
    # These entries were retired in the mobile desktop. Keep its new IME data.
    shutil.rmtree(desktop/"opt"/"pen-notes")
    shutil.rmtree(desktop/"usr/lib/kruftle")
    shutil.rmtree(desktop/"opt/localsend_app")
    for path in kb.glob("pinyin*"):
        copy(path, desktop/"share/pen-keyboard"/path.name)
    unpack(dist/"mobile-session/localsend.tar.gz", parts["localsend"]/"desktop-apps/opt")
    subprocess.run(["sh", str(root/"tools/build-localsend-window.sh"),
                    str(parts["localsend"]/"desktop-apps/opt/localsend_app")], check=True)
    unpack(root/"build/piliplus-arm64.tar.gz", parts["piliplus"]/"desktop-apps/opt")
    pili = parts["piliplus"]/"desktop-apps/opt/piliplus"
    for path in patch.glob("libasound_module_*_pulse.so"):
        copy(path, pili/"alsa-lib"/path.name)
    for name in ("libavcodec.so.59","libavutil.so.57","librockchip_mpp.so.1"):
        copy(media/name, pili/"rk-codecs"/name)
    copy(patch/"piliplus-xdg-user-dir.sh", pili/"bin/xdg-user-dir")
    copy(patch/"pili-FontManifest.json", pili/"data/flutter_assets/FontManifest.json")
    font = pili/"data/flutter_assets/fonts/PenSansCJK.otf"
    font.unlink(missing_ok=True)
    font.symlink_to(os.path.relpath(parts["piliplus"]/"runtime/share/fonts/NotoSansCJKsc-Regular.otf",font.parent))
    unpack(dist/"PiliPlus-RK3562-touch-audio-power.tar.gz", stage/"patch")
    latest = stage/"patch/PiliPlus-RK3562-touch-audio-power"
    # The application AOT comes from the staged PiliPlus build above.
    for name, target in [("piliplus","piliplus"),("libmedia_kit_video_plugin.so","lib/libmedia_kit_video_plugin.so")]:
        copy(latest/name, pili/target)
    (pili/"piliplus").chmod(0o755)
    requires = split_pili_runtime(parts, pili)
    engine = "flutter-gtk-3.47.9"
    engine_dir = Path("components")/engine
    icu = engine_dir/"data/icudtl.dat"
    (parts[engine]/icu).parent.mkdir(parents=True, exist_ok=True)
    (pili/"data/icudtl.dat").rename(parts[engine]/icu)
    def component_link(app, bundle, path, target):
        path.unlink(missing_ok=True)
        path.symlink_to(os.path.relpath(target, path.parent.relative_to(parts[app])))
    component_link("piliplus", pili, pili/"data/icudtl.dat", icu)
    local = parts["localsend"]/"desktop-apps/opt/localsend_app"
    rebuilt = stage/"localsend-aot"
    unpack(root/"build/localsend-gtk-aot.tar.gz", rebuilt)
    (rebuilt/"localsend_app").replace(local/"localsend_app")
    shutil.rmtree(local/"data/flutter_assets")
    (rebuilt/"flutter_assets").rename(local/"data/flutter_assets")
    (rebuilt/"lib/libapp.so").replace(local/"lib/libapp.so")
    music = parts["yeteasemusic"]/"desktop-apps/opt/yeteasemusic"
    unpack(root/"build/yeteasemusic-arm64.tar.gz", music)
    for kind in ("pcm", "ctl", "conf"):
        plugin = f"libasound_module_{kind}_pulse.so"
        copy(patch/plugin, music/"alsa-lib"/plugin)
    for rel in ("lib/libflutter_linux_gtk.so", "data/icudtl.dat"):
        target = engine_dir/rel
        if sha(music/rel) != sha(parts[engine]/target):
            raise ValueError(f"YetEaseMusic SDK differs from PiliPlus: {rel}")
        for app, bundle in (("localsend", local), ("yeteasemusic", music)):
            component_link(app, bundle, bundle/rel, target)
            requires[app] = {engine}
    # Both clients pin window_manager 0.5.2. Use the small-output fix in both.
    shutil.copy2(local/"lib/libwindow_manager_plugin.so", music/"lib/libwindow_manager_plugin.so")
    shutil.copy2(local/"window-manager-LICENSE", music/"window-manager-LICENSE")
    program = parts["program"]
    # Unpack the normalized, executable program tree prepared by the native build.
    unpack(Path(program_path),program)
    gpu_archive = root/"build/local-gpu-runtime.tar.gz"
    if sha(gpu_archive) != "28c07962cf3a8e9ed190b6afb23a3a21db3d0a30cf55b703983ccc569d067258":
        raise ValueError("Unexpected Orange 5.10.160 Mali driver archive")
    gpu = parts["gpu-orange"]/"gpu-runtime"
    unpack(gpu_archive,gpu)
    gpu_files = sorted(p for p in gpu.rglob("*") if p.is_file())
    for path in gpu_files:
        path.chmod(0o755 if path.name == "wpe-gpu-probe" else 0o644)
    (program/"flutter-gpu.sha256").write_text("".join(
        f"{sha(p)}  {p.relative_to(gpu)}\n" for p in gpu_files))
    copy(root/"amr/run-denial.sh",program/"run-denial.sh")
    for name in ("pen-system-volume.sh","pen-speaker-volume.tsv"):
        copy(root/"amr"/name,program/name)
    for name in ("MaterialIcons-Regular.otf","MaterialIcons_LICENSE.txt"):
        copy(kb/name,program/"shell-fonts"/name)
    # 其它板型的 program 树由 compose-release --part program=<dir> 提供；
    # 本打包入口固定面向 Orange profile，但 prepare 脚本改为按 profile 声明读取。
    profiles, _apps = load_catalog(root/"catalog")
    copy(root/prepare_script(profiles["rk3562-orange-v10"]),program/"prepare-device.sh")
    subprocess.run(["sh", root/"tools/stage-app-center.sh", program], check=True)
    subprocess.run(["sh", root/"tools/build-notification-helper.sh", program], check=True)
    subprocess.run(["sh", root/"tools/build-gtk-file-chooser.sh", program], check=True)
    # Sources remain available from the distribution server without occupying pen storage.
    sources = out/"sources"
    sources.mkdir(exist_ok=True)
    subprocess.run([sys.executable, root/"tools/prepare-upower.py", "--stage", program/"services", "--sources", sources], check=True)
    compiler = root.parent.parent/"flutter-rk3562/tools/aarch64--glibc--stable-2018.11-1/bin/aarch64-buildroot-linux-gnu-gcc"
    subprocess.run([sys.executable, root/"tools/prepare-bluetooth-audio.py", "--stage",
                    program/"bluetooth-audio", "--compiler", compiler], check=True)
    (program/"denial-rk3562-packaging-source.zip").unlink(missing_ok=True)
    for path in program.glob("*.zip"):
        shutil.move(path,sources/path.name)
    (program/"files.sha256").unlink(missing_ok=True)
    (program/"files.sha256").write_text("".join(f"{sha(p)}  {p.relative_to(program)}\n" for p in sorted(program.rglob("*")) if p.is_file() and not p.is_symlink()))
    # Windows-staged runtime files carry 0777. For identical dependencies keep executable access when any consumer needs it.
    copies = collections.defaultdict(list)
    for name,folder in parts.items():
        if name in ("shared","program","gpu-orange"): continue
        for path in sorted(folder.rglob("*")):
            if path.is_symlink() or not path.is_file(): continue
            if path.stat().st_size>=4096:
                copies[sha(path)].append((name,path))
    links = collections.defaultdict(list)
    saved = 0
    for name,folder in parts.items():
        if name != "shared":
            (folder.parent/"checksums").write_text("".join(f"{sha(p)}  tree/{p.relative_to(folder)}\n" for p in sorted(folder.rglob("*")) if p.is_file() and not p.is_symlink()))
    for digest,items in copies.items():
        if len({name for name,path in items})<2: continue
        mode = 0o755 if any(p.stat().st_mode & 0o111 for _,p in items) else 0o644
        physical = len({(p.stat().st_dev,p.stat().st_ino) for _,p in items})
        key = f"{digest}-{mode:o}"
        shared = parts["shared"]/key
        shutil.copy2(items[0][1],shared)
        shared.chmod(mode)
        for name,path in items:
            rel = str(path.relative_to(parts[name]))
            if "\n" in rel or "\t" in rel: raise ValueError(rel)
            links[name].append(key+"\t"+rel)
            path.unlink()
        saved += (physical-1)*shared.stat().st_size
    shared = parts["shared"]
    (shared.parent/"checksums").write_text("".join(f"{p.name.split('-')[0]}  tree/{p.name}\n" for p in sorted(shared.iterdir())))
    profiles, app_index = load_catalog()
    catalog = release_header(profiles["rk3562-orange-v10"], app_index)
    catalog["version"] = version
    catalog["parts"] = []
    for name,folder in parts.items():
        if links[name]:
            (folder.parent/"shared-links").write_text("\n".join(sorted(links[name]))+"\n")
        part = archive(name, folder.parent, out)
        print(name, part["size"], flush=True)
        if name in requires:
            if name not in {app["part"] for app in catalog["apps"]}:
                part["component"] = True
            if requires[name]:
                part["requires"] = sorted(requires[name])
        catalog["parts"].append(part)
    (out/"release.json").write_text(json.dumps(catalog,indent=2)+"\n")
    previous = sorted((p for p in dist.glob("online-*") if (p / "release.json").is_file()), reverse=True)
    print("Existing archive bytes linked:", share_blobs(out, previous), flush=True)
    finish_release(out, target_release)
    print("Shared bytes avoided across paths:",saved)
