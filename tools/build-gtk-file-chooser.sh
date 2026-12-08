#!/bin/sh
set -eu
port=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
sysroot=${PEN_SYSROOT:-/opt/pen-mobile-build/sysroot}
export PKG_CONFIG_SYSROOT_DIR=$sysroot
export PKG_CONFIG_LIBDIR=$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:$sysroot/usr/share/pkgconfig
clang --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld \
    -Wall -Wextra -Werror -O2 -fPIC -shared "$port/amr/gtk-file-chooser.c" \
    $(pkg-config --cflags --libs gtk+-3.0) -o "$1/gtk-file-chooser.so"
