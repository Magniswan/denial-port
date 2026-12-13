#!/bin/bash
set -eu
cd "$(dirname "$0")"
out=../../build/stock-miniapp
sys=${SYSROOT:-/opt/pen-mobile-build/sysroot}
cc=${CC:-/mnt/d/CodexWork/flutter-rk3562/tools/aarch64--glibc--stable-2018.11-1/bin/aarch64-buildroot-linux-gnu-gcc}
mkdir -p "$out/include"
cp "$sys"/usr/include/{wayland-*.h,xf86drm*.h} "$out/include/"
xml=$sys/usr/share/wayland-protocols/stable/xdg-shell/xdg-shell.xml
wayland-scanner client-header "$xml" "$out/xdg-shell.h"
wayland-scanner private-code "$xml" "$out/xdg-shell.c"
opts=(-std=gnu11 -O2 -Wall -Wextra -Werror -Wno-unused-parameter -I"$out/include" -I"$out" -I"$sys/usr/include/libdrm")
"$cc" "${opts[@]}" -shared -fPIC falcon.c -ldl -pthread -o "$out/falcon-window.so"
"$cc" "${opts[@]}" window.c "$out/xdg-shell.c" ../../dist/runtime/system/usr/lib/aarch64-linux-gnu/libwayland-client.so.0 -Wl,--allow-shlib-undefined -o "$out/stock-window"
