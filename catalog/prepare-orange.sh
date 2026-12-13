#!/bin/sh
# Only selected by the Orange firmware profile. Called before activating the release.
set -eu
release=$1
. "$release/device-profile.sh"
pen_matches && [ "$pen_gpu" = orange ] || exit 92
gpu=$release/gpu-runtime
test -x "$gpu/libexec/wpe-gpu-probe" &&
    (cd "$gpu" && sha256sum -c "$release/flutter-gpu.sha256" >/dev/null) || {
    echo 'Mali 驱动分包未通过校验，请重新下载 / 更新'
    exit 1
}
libs=$release/runtime/system/usr/lib/aarch64-linux-gnu
bundle=$release/runtime/denial/usr/lib/denial/flutter
timeout -k 2 45 "$libs/ld-linux-aarch64.so.1" --inhibit-cache --library-path "$libs:$release/runtime/system/lib/aarch64-linux-gnu" "$release/aot-check" "$bundle/lib/libflutter_engine.so" "$release/denial-shell-aot.so" "$bundle/data/flutter_assets" "$bundle/data/icudtl.dat"
