import subprocess
import sys
import zipfile
from pathlib import Path

root, output = map(Path, sys.argv[1:])
files = subprocess.check_output(
    ["git", "-C", str(root), "ls-files", "-z", "--cached", "--others", "--exclude-standard"]
).decode().split("\0")
with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED) as archive:
    for name in sorted(set(files) - {""}):
        path = root / name
        if path.is_file():
            archive.write(path, name)
