"""Exercise installation/migration on a host, with only hardware probes mocked."""
import hashlib
import os
import pathlib
import subprocess
import tarfile
import tempfile

source = pathlib.Path(__file__).resolve().parents[1] / "amr/install-denial.sh"

with tempfile.TemporaryDirectory() as temporary:
    base = pathlib.Path(temporary)
    assets, root, legacy, mocks = [base / name for name in ("assets", "installed", "legacy", "bin")]
    for path in (assets, root, legacy, mocks):
        path.mkdir()

    def write(path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
        path.chmod(0o700)

    def pack(folder, output):
        with tarfile.open(output, "w:gz") as archive:
            for path in sorted(folder.rglob("*")):
                archive.add(path, arcname=path.relative_to(folder), recursive=False)

    def digest(path):
        return hashlib.sha256(path.read_bytes()).hexdigest()

    write(mocks / "uname", '#!/bin/sh\ncase "$1" in -m) echo aarch64;; -r) echo test-kernel;; esac\n')
    write(base / "compatible", "test,pen\n")
    script = base / "install.sh"
    write(script, source.read_text().replace("/proc/device-tree/compatible", str(base / "compatible")))
    write(assets / "install-profile.conf", f"DENIAL_INSTALL_ROOT={root}\nDENIAL_DEVICE_COMPATIBLE=test,pen\nDENIAL_KERNEL_RELEASE=test-kernel\n")
    write(legacy / "config/denial/settings.json", "old settings\n")
    write(legacy / "data/notes.txt", "keep my note\n")
    (legacy / "data/fonts").symlink_to(legacy / "old-runtime/fonts")
    gpu = legacy / "gpu-runtime"
    write(gpu / "runtime/gpu-runtime.sh", "gpu fixture\n")
    runtime = base / "runtime-input"
    write(runtime / "runtime/system/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1",
          '#!/bin/sh\nwhile [ "$#" -gt 0 ]; do case "$1" in --inhibit-cache) shift;; --library-path) shift 2;; *) exec "$@";; esac; done\n')
    desktop = base / "desktop-input"
    write(desktop / "desktop-apps/desktop-runtime-version", "fixture\n")
    pack(runtime, assets / "denial-runtime.tar.gz")
    pack(desktop, assets / "desktop-apps.tar.gz")
    program = base / "program"
    write(program / "aot-check", '#!/bin/sh\nexit "${TEST_AOT_RESULT:-0}"\n')
    write(program / "display-session", "#!/bin/sh\nexit 99\n")
    write(program / "run-denial.sh", '#!/bin/sh\necho "$1|$2|$3" >"$TEST_LAUNCH_TRACE"\n')
    write(program / "flutter-gpu.sha256", f"{digest(gpu / 'runtime/gpu-runtime.sh')}  runtime/gpu-runtime.sh\n")

    def payload():
        files = sorted(path for path in program.rglob("*") if path.is_file() and path.name != "files.sha256")
        write(program / "files.sha256", "".join(f"{digest(path)}  {path.relative_to(program)}\n" for path in files))
        pack(program, assets / "program.tar.gz")
        names = ("program.tar.gz", "denial-runtime.tar.gz", "desktop-apps.tar.gz")
        write(assets / "payload.sha256", "".join(f"{digest(assets / name)}  {name}\n" for name in names))

    env = dict(os.environ, PATH=f"{mocks}:{os.environ['PATH']}", TEST_LAUNCH_TRACE=str(base / "trace"))

    def run(mode="install", result=0, **extra):
        completed = subprocess.run(["bash", str(script), str(assets), str(root), mode, str(legacy)],
                                   env=dict(env, **extra), text=True, capture_output=True)
        assert completed.returncode == result, (completed.returncode, completed.stdout, completed.stderr)
        return completed

    payload()
    run()
    first = (root / "current").resolve()
    assert (root / "config/denial/settings.json").read_text() == "old settings\n"
    assert (root / "data/notes.txt").read_text() == "keep my note\n"
    assert (legacy / "data/notes.txt").exists()
    assert (root / "data/fonts").readlink() == root / "current/runtime/share/fonts"
    assert not (base / "trace").exists()

    # Run the real session storage setup without entering DRM or starting the compositor.
    runner = source.with_name("run-denial.sh").read_text()
    storage = runner[runner.index("export HOME=$persist"):runner.index("export XKB_CONFIG_ROOT=")]

    def setup_storage(release, persist=root):
        write(release / "denial-command.sh", "#!/bin/sh\n")
        subprocess.run(["sh", "-euc", storage], check=True, stdout=subprocess.DEVNULL, env=dict(
            env, state=str(root), persist=str(persist), runtime=str(release / "runtime"),
            assets=str(release), denial="", loader="", library_path="", DENIAL_USE_STOCK_SHELL="1"))

    fonts = root / "data/fonts"
    stable = root / "current/runtime/share/fonts"
    write(first / "runtime/share/fonts/font", "first")
    fonts.unlink()
    setup_storage(first)
    assert fonts.readlink() == stable
    second = root / "releases/online-next"
    write(second / "runtime/share/fonts/font", "second")
    (root / "current").unlink()
    (root / "current").symlink_to(second)
    assert (fonts / "font").read_text() == "second"
    for old in (first, root / "releases/online-pruned"):
        fonts.unlink()
        fonts.symlink_to(old / "runtime/share/fonts")
        setup_storage(second)
        setup_storage(second)
        assert fonts.readlink() == stable and (fonts / "font").read_text() == "second"
    (root / "current").unlink()
    (root / "current").symlink_to(first)
    custom = base / "custom"
    personal = custom / "data/fonts"
    write(personal / "own", "keep")
    setup_storage(first, custom)
    assert (personal / "own").read_text() == "keep" and not personal.is_symlink()
    personal.rename(custom / "personal")
    for target in (custom / "personal", custom / "unmounted"):
        personal.symlink_to(target)
        setup_storage(first, custom)
        assert personal.readlink() == target
        personal.unlink()

    write(root / "data/notes.txt", "edited after migration\n")
    run()
    assert (root / "current").resolve() == first
    assert (root / "data/notes.txt").read_text() == "edited after migration\n"
    # Make the old Falcon installation unavailable: the new runtime is independent.
    legacy.rename(base / "legacy-saved")
    run("desktop")
    assert (base / "trace").read_text().strip() == f"{first}|{root}|desktop"
    (base / "trace").unlink()
    write(program / "revision", "new candidate\n")
    payload()
    run("desktop", result=6, TEST_AOT_RESULT="6")
    assert (root / "current").resolve() == first
    assert not (base / "trace").exists()
    # A corrupted payload must fail before extraction or selection.
    with (assets / "program.tar.gz").open("ab") as output:
        output.write(b"bad payload")
    run(result=1)
    assert (root / "current").resolve() == first
    payload()
    # Directory development must keep the selected verified runtime even when
    # the launcher's bundled payload contains a different candidate.
    write(root / "use-installed-release", "")
    run("desktop", TEST_AOT_RESULT="6")
    assert (root / "current").resolve() == first
    assert (base / "trace").read_text().strip() == f"{first}|{root}|desktop"
    (base / "trace").unlink()
    run("install", TEST_AOT_RESULT="6")
    assert (root / "current").resolve() == first
    assert not (base / "trace").exists()
    (root / "use-installed-release").unlink()
    write(base / "compatible", "wrong,device\n")
    run(result=92)
    print("Passed: migration, font link recovery, repeat install, independent startup, incompatible AOT, corrupt payload, directory mode, device mismatch")
