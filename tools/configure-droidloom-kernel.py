"""Resolve a reference Kconfig separately from the vendor and GPU build trees."""
from pathlib import Path
import json
import os
import shutil
import subprocess

root = Path(__file__).resolve().parents[1]
work = Path.home() / '.cache/pen-mobile/droidloom-experiment'
source = work / 'kernel_rk3562-5694166b64e754c4f5004b114a30ef208aa76a06'
output = work / 'kernel-config'
output.mkdir(exist_ok=True)
compiler = '/mnt/d/CodexWork/qt-rk3562/gcc10/gcc-arm-10.3-2021.07-x86_64-aarch64-none-linux-gnu/bin/aarch64-none-linux-gnu-'
command = ['make', '-C', str(source), f'O={output}', 'ARCH=arm64', f'CROSS_COMPILE={compiler}']
log = root / 'build/droidloom-reference-kconfig.log'
with log.open('w') as stream:
    # This WSL image retains a built Linux 5.10 Kconfig tool but no host make.
    # Use it directly when available; keep every output in the experiment tree.
    conf = Path.home() / 'linux-5.10.160-kbuild-20260822/linux-5.10.160/scripts/kconfig/conf'
    environment = dict(os.environ, srctree=str(source), ARCH='arm64', SRCARCH='arm64',
                       KERNELVERSION='5.10.226', KCONFIG_CONFIG=str(output / '.config'),
                       CC=compiler + 'gcc', LD=compiler + 'ld',
                       CC_VERSION_TEXT=subprocess.check_output([compiler + 'gcc', '--version'], text=True).splitlines()[0])
    if conf.is_file():
        configure = [str(conf), '--defconfig=' + str(source / 'arch/arm64/configs/rk3562_linux_dictpen_defconfig'), str(source / 'Kconfig')]
        resolve = [str(conf), '--olddefconfig', str(source / 'Kconfig')]
        subprocess.run(configure, env=environment, cwd=output, stdout=stream, stderr=subprocess.STDOUT, check=True)
    else:
        resolve = command + ['olddefconfig']
        subprocess.run(command + ['rk3562_linux_dictpen_defconfig'], stdout=stream, stderr=subprocess.STDOUT, check=True)
    fragment = root / 'tools/droidloom-kernel.fragment'
    requested = dict(line.split('=', 1) for line in fragment.read_text().splitlines() if line.startswith('CONFIG_'))
    config = output / '.config'
    retained = [line for line in config.read_text().splitlines()
                if line.split('=', 1)[0] not in requested and
                not (line.startswith('# CONFIG_') and line.split()[1] in requested)]
    config.write_text('\n'.join(retained) + '\n' + fragment.read_text())
    subprocess.run(resolve, env=environment, cwd=output, stdout=stream, stderr=subprocess.STDOUT, check=True)
resolved = (output / '.config').read_text()
values = dict(line.split('=', 1) for line in resolved.splitlines() if line.startswith('CONFIG_') and '=' in line)
missing = {key: {'requested': value, 'resolved': values.get(key)} for key, value in requested.items() if values.get(key) != value}
shutil.copyfile(output / '.config', root / 'build/droidloom-reference.config')
(root / 'build/droidloom-reference-kconfig.json').write_text(json.dumps({
    'reference_only': True,
    'source_commit': '5694166b64e754c4f5004b114a30ef208aa76a06',
    'source_version': '5.10.226',
    'device_version': '5.10.160',
    'requested': requested,
    'unresolved': missing,
}, indent=2) + '\n')
print('Reference configuration resolved; NOT a device-compatible boot image')
print('unresolved:', json.dumps(missing))
if missing:
    raise SystemExit(1)
