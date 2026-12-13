#!/bin/sh
# Only selected by the MELON firmware profile. Called before activating the release.
#
# MELON（rockchip,rk3562-melon-v10）实测画像与 Orange 一致的部分：
#   aarch64 / 5.10.160 / glibc 2.36 / Mali-G52 r1p0 / DSI 480x960 / fts_ts 触控。
# 因此沿用同样的 AOT 与 Mali 分包校验；板级放行条件改为 melon 的 compatible。
set -eu
release=$1
test "$(uname -m)" = aarch64 && test "$(uname -r)" = 5.10.160 &&
    tr '\000' '\n' </proc/device-tree/compatible | grep -Fxq rockchip,rk3562-melon-v10 || exit 92
# 可见区是 266x960 的窄条，竖屏渲染字号过小；与原厂界面一致默认横屏。
# 用户已有的 hardware.conf 不覆盖，方便自行调整缩放或方向。
root=${2:-}
if [ -n "$root" ] && [ ! -e "$root/hardware.conf" ]; then
    # 真机实测：90° 才是与原厂界面一致的横向布局，270° 会上下颠倒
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
