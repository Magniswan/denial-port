#!/bin/sh
set -eu
work=/opt/pen-mobile-build
sysroot=$work/sysroot
clang --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld \
    -I"$sysroot/usr/include/freetype2" "$(dirname "$0")/pili-font-probe.c" -lfontconfig \
    -o "$(dirname "$0")/../build/pili-font-probe"
