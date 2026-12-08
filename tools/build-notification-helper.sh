#!/bin/sh
set -eu
port=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
sysroot=${PEN_SYSROOT:-/opt/pen-mobile-build/sysroot}
export PKG_CONFIG_SYSROOT_DIR=$sysroot
export PKG_CONFIG_LIBDIR=$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:$sysroot/usr/share/pkgconfig
mkdir -p "$1/desktop-apps/bin"
clang --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld \
  -O2 "$port/amr/notify.c" $(pkg-config --cflags --libs gio-2.0) -o "$1/desktop-apps/bin/denial-notify"
