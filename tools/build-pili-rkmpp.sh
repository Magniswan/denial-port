#!/bin/sh
set -eu
work=/opt/pen-mobile-build
sysroot=$work/sysroot
base=$work/rkmpp
python3 "$(dirname "$0")/patch-rkmpp-backpressure.py"
if [ "${1:-}" != --incremental ]; then
python3 - "$sysroot" <<'PY'
from pathlib import Path
import os, sys
root = Path(sys.argv[1])
for link in root.rglob('*'):
    if not link.is_symlink(): continue
    target = os.readlink(link)
    if target.startswith('/') and (root / target.lstrip('/')).exists():
        link.unlink()
        link.symlink_to(os.path.relpath(root / target.lstrip('/'), link.parent))
PY
mkdir -p "$sysroot/usr/include/rockchip"
cp "$base/mpp-jellyfin-mpp/inc/"*.h "$sysroot/usr/include/rockchip/"
cp "$(dirname "$0")/../build/librockchip_mpp.so.0" "$sysroot/usr/lib/aarch64-linux-gnu/librockchip_mpp.so.1"
ln -sf librockchip_mpp.so.1 "$sysroot/usr/lib/aarch64-linux-gnu/librockchip_mpp.so"
cat >"$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig/rockchip_mpp.pc" <<'EOF'
prefix=/usr
libdir=${prefix}/lib/aarch64-linux-gnu
includedir=${prefix}/include
Name: rockchip_mpp
Description: Rockchip MPP ABI headers with the device's own shared library
# Header API version from the source's rockchip_mpp.pc.cmake. The actual
# linked library is the firmware build 7d6c3974, validated separately.
Version: 1.3.9
Libs: -L${libdir} -lrockchip_mpp
Cflags: -I${includedir}
EOF
export PKG_CONFIG_SYSROOT_DIR=$sysroot
export PKG_CONFIG_LIBDIR=$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:$sysroot/usr/share/pkgconfig
cd "$base/ffmpeg-5.1.8"
./configure --prefix="$base/install" --enable-cross-compile --arch=aarch64 --target-os=linux \
    --cc='clang --target=aarch64-linux-gnu' --cxx='clang++ --target=aarch64-linux-gnu' \
    --sysroot="$sysroot" --extra-cflags="--gcc-toolchain=$sysroot/usr" \
    --extra-ldflags="--gcc-toolchain=$sysroot/usr -fuse-ld=lld" \
    --ar=llvm-ar --ranlib=llvm-ranlib --strip=llvm-strip-18 \
    --enable-shared --disable-static --disable-doc --disable-debug --disable-programs \
    --disable-autodetect --enable-version3 --enable-rkmpp --enable-libdrm --enable-zlib --enable-libdav1d --enable-libwebp \
    --disable-muxers --disable-demuxers --disable-filters --disable-protocols \
    --disable-avdevice --disable-avfilter --disable-avformat --disable-postproc \
    --disable-swscale --disable-swresample
fi
cd "$base/ffmpeg-5.1.8"
cpus=$(python3 -c 'import os; a=sorted(os.sched_getaffinity(0)); print(",".join(map(str,a[:max(1,len(a)-4)])))')
taskset -c "$cpus" make -j8 libavcodec/libavcodec.so libavutil/libavutil.so
mkdir -p "$base/install/lib"
cp libavcodec/libavcodec.so.59 "$base/install/lib/"
cp libavutil/libavutil.so.57 "$base/install/lib/"
llvm-strip-18 --strip-unneeded "$base/install/lib/"*.so.*
clang --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld \
    "$(dirname "$0")/pili-rkmpp-probe.c" -lavformat -lavcodec -lavutil \
    -o "$(dirname "$0")/../build/pili-rkmpp-probe"
