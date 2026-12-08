#!/bin/sh
set -eu
work=/opt/pen-mobile-build
sysroot=$work/sysroot
base=$work/rkmpp
tools=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
for target in rkmpp mpv; do
    case "$target" in rkmpp) libs='-lavformat -lavcodec -lavutil' ;; mpv) libs=-lmpv ;; esac
    clang --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld \
        "$tools/pili-$target-probe.c" $libs -o "$tools/../build/pili-$target-probe"
    timeout -k 2 45 "$tools/../../downloads/qemu-host/usr/bin/qemu-aarch64" -E LD_BIND_NOW=1 -L "$sysroot" "$sysroot/lib/ld-linux-aarch64.so.1" \
        --library-path "$base/install/lib:$work/delivery/piliplus/lib:$sysroot/usr/lib/aarch64-linux-gnu:$sysroot/lib/aarch64-linux-gnu" \
        "$tools/../build/pili-$target-probe" --list
done
