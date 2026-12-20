#!/bin/sh
# Only selected by the MELON firmware profile. Called before activating the release.
#
# MELON（rockchip,rk3562-melon-v10）实测：aarch64 / 5.10.160 / glibc 2.36 /
# Mali-G52 / DSI 480x960 / fts_ts 触控。沿用 Orange 的 AOT 与 Mali 分包校验。
set -eu
release=$1
. "$release/device-profile.sh"
pen_matches && [ "$pen_gpu" = orange ] || exit 92
# 可见区是 266x960 的窄条，竖屏渲染字号过小；与原厂界面一致默认横屏。
# 真机实测 90° 才与原厂同向，270° 上下颠倒。已有配置不覆盖。
root=${2:-}
if [ -n "$root" ] && [ ! -e "$root/hardware.conf" ]; then
    printf 'DENIAL_PANEL_ORIENTATION=90\n' >"$root/hardware.conf"
fi
gpu=$release/gpu-runtime
test -x "$gpu/libexec/wpe-gpu-probe" &&
    (cd "$gpu" && sha256sum -c "$release/flutter-gpu.sha256" >/dev/null) || {
    echo 'Mali 驱动分包未通过校验，请重新下载 / 更新'
    exit 1
}
libs=$release/runtime/system/usr/lib/aarch64-linux-gnu
bundle=$release/runtime/denial/usr/lib/denial/flutter
timeout -k 2 45 "$libs/ld-linux-aarch64.so.1" --inhibit-cache --library-path "$libs:$release/runtime/system/lib/aarch64-linux-gnu" "$release/aot-check" "$bundle/lib/libflutter_engine.so" "$release/denial-shell-aot.so" "$bundle/data/flutter_assets" "$bundle/data/icudtl.dat"
