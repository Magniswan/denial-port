"""Check that the persistent UPower daemon releases inherited desktop locks."""
import fcntl
import os
from pathlib import Path
import shlex
import subprocess
import tempfile


root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="denial-upower-fds-") as directory:
    stage = Path(directory)
    probe = stage / "probe.py"
    probe.write_text(
        "import os, sys\n"
        "from pathlib import Path\n"
        "for entry in Path('/proc/self/fd').iterdir():\n"
        "    try: target = os.readlink(entry)\n"
        "    except FileNotFoundError: continue\n"
        "    assert target != sys.argv[1], 'Inherited desktop lock: ' + str(entry)\n"
    )
    lock = stage / "launch.lock"
    service = stage / "upower-service.sh"
    source = (root / "tools/upower-service.sh").read_text()
    command = "exec python3 " + shlex.quote(str(probe)) + " " + shlex.quote(str(lock))
    assert source.count("exec /lib/ld-linux-aarch64.so.1") == 1
    service.write_text(source.replace("exec /lib/ld-linux-aarch64.so.1", command))
    with lock.open("w") as stream:
        fcntl.flock(stream, fcntl.LOCK_EX)
        high_descriptor = fcntl.fcntl(stream.fileno(), fcntl.F_DUPFD, 72)
        try:
            subprocess.run(
                ["bash", service, "daemon"],
                pass_fds=(stream.fileno(), high_descriptor),
                check=True,
            )
        finally:
            os.close(high_descriptor)
print("PASS: UPower daemon released inherited low and high file descriptors")
