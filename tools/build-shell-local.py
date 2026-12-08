import os
from pathlib import Path
import subprocess
import sys

workspace = Path(__file__).resolve().parents[2]
source = workspace / 'denial'
target = Path('/opt/pen-mobile-build/denial')
for name in ['plugins', 'packages', 'dart_shell', 'packaging', 'protocol']:
    destination = target / name
    if destination.is_symlink():
        assert destination.resolve() == (source / name).resolve(), destination
        destination.unlink()
    destination.mkdir(parents=True, exist_ok=True)
    subprocess.run(['rsync', '-a', '--exclude=build', '--exclude=.dart_tool', '--exclude=.git',
                    str(source / name) + '/', str(destination) + '/'], check=True)
cpus = sorted(os.sched_getaffinity(0))
os.sched_setaffinity(0, cpus[:max(1, len(cpus) - 4)])
env = dict(os.environ, DENIAL_SHELL_SOURCE_ROOT=str(target))
subprocess.run([sys.executable, workspace / 'denial-port/tools/build-shell.py'], env=env, check=True)
