#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
build=$root/build/wayland-gpu
cc=${PEN_PORT_CC:-/mnt/d/CodexWork/flutter-rk3562/tools/aarch64--glibc--stable-2018.11-1/bin/aarch64-buildroot-linux-gnu-gcc}
mkdir -p "$build/include" "$root/dist/settings-gpu"
cp /usr/include/wayland-client.h /usr/include/wayland-client-core.h \
    /usr/include/wayland-client-protocol.h /usr/include/wayland-util.h \
    /usr/include/wayland-version.h /usr/include/gbm.h "$build/include/"
protocol=$root/amr/protocols/linux-dmabuf-v1.xml
wayland-scanner client-header "$protocol" "$build/dmabuf.h"
wayland-scanner private-code "$protocol" "$build/dmabuf.c"
gpu=$root/../../flutter-rk3562/device-package/payload/mali
wl=$root/dist/runtime/system/usr/lib/aarch64-linux-gnu/libwayland-client.so.0
"$cc" -std=gnu11 -O2 -Wall -Wextra -Werror -fPIC -shared \
    -Wl,-Bsymbolic-functions -Wl,-soname,libEGL.so.1 -Wl,--no-as-needed \
    -I"$build/include" -I"$build" "$root/amr/settings-wayland-egl.c" "$build/dmabuf.c" \
    "$wl" -L"$gpu" -l:libmali.so.1 -l:libgbm.so.1 -ldl \
    -o "$root/dist/settings-gpu/libEGL.so.1"
ln -sfn libEGL.so.1 "$root/dist/settings-gpu/libwayland-egl.so.1"
"$cc" -std=gnu11 -O2 -Wall -Wextra -Werror -I"$build/include" \
    "$root/amr/settings-egl-check.c" "$wl" -Wl,--allow-shlib-undefined -ldl \
    -o "$root/dist/settings-gpu/settings-egl-check"
