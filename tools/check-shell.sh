#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
runtime=$root/dist/runtime
libs=$runtime/system/usr/lib/aarch64-linux-gnu
bundle=$runtime/denial/usr/lib/denial/flutter
timeout -k 2 60 "$root/../downloads/qemu-host/usr/bin/qemu-aarch64" \
    "$libs/ld-linux-aarch64.so.1" --inhibit-cache \
    --library-path "$libs:$runtime/system/lib/aarch64-linux-gnu" "$2" \
    "$bundle/lib/libflutter_engine.so" "$1" "$bundle/data/flutter_assets" "$bundle/data/icudtl.dat"
