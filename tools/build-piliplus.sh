#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=/opt/pen-mobile-build
sdk=$work/flutter
sysroot=$work/sysroot
export PKG_CONFIG_SYSROOT_DIR=$sysroot
export PKG_CONFIG_LIBDIR=$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:$sysroot/usr/lib/pkgconfig:$sysroot/usr/share/pkgconfig
export CFLAGS="--sysroot=$sysroot --gcc-toolchain=$sysroot/usr"
export CXXFLAGS=$CFLAGS
export LDFLAGS="--sysroot=$sysroot --gcc-toolchain=$sysroot/usr -fuse-ld=lld"
export CMAKE_BUILD_PARALLEL_LEVEL=8
cd "$work/piliplus"
sh "$root/tools/apply-app-notifications.sh" piliplus "$PWD"
python3 "$root/tools/patch-pili-video-output.py"
dm_source=$(python3 -c 'import json, pathlib, urllib.parse as url
config = pathlib.Path(".dart_tool/package_config.json").resolve()
package = next(p for p in json.loads(config.read_bytes())["packages"] if p["name"] == "canvas_danmaku")
print(url.unquote(url.urlparse(url.urljoin(config.as_uri(), package["rootUri"])).path))')
dm_patch=$root/tools/pili-danmaku-font.patch
if ! git -C "$dm_source" apply --reverse --check "$dm_patch" 2>/dev/null; then
    git -C "$dm_source" apply "$dm_patch"
fi
cpus=$(python3 -c 'import os; cpus=sorted(os.sched_getaffinity(0)); print(",".join(map(str,cpus[:max(1,len(cpus)-4)])))')
taskset -c "$cpus" "$sdk/bin/flutter" build linux --release --target-platform=linux-arm64 \
    --target-sysroot="$sysroot" --dart-define=PILIPLUS_PEN=true --no-pub -v
