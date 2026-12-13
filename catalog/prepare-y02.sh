#!/bin/sh
# Only selected by the Y02 firmware profile. Called before activating the release.
set -eu
release=$1
. "$release/device-profile.sh"
pen_matches && [ "$pen_gpu" = y02 ] || exit 92
libs=$release/runtime/system/usr/lib/aarch64-linux-gnu
assets=$(cd "$release" && pwd -P)
. "$assets/y02-gpu.sh"
y02_validate || { echo 'Y02 固件或 GPU 分包校验失败'; exit 1; }
bundle=$release/runtime/denial/usr/lib/denial/flutter
timeout -k 2 45 "$libs/ld-linux-aarch64.so.1" --inhibit-cache --library-path "$libs:$release/runtime/system/lib/aarch64-linux-gnu" "$release/aot-check" "$bundle/lib/libflutter_engine.so" "$release/denial-shell-aot.so" "$bundle/data/flutter_assets" "$bundle/data/icudtl.dat"
