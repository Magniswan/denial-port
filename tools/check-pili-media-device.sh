#!/bin/sh
set -eu
patch=$1
test "$(uname -m)" = aarch64
grep -q 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible
(cd "$patch" && sha256sum -c SHA256SUMS)
desktop=/userdisk/denial/current/desktop-apps
export LD_LIBRARY_PATH=$patch:$desktop/opt/piliplus/lib:$desktop/usr/lib/aarch64-linux-gnu:$desktop/lib/aarch64-linux-gnu
chmod 755 "$patch/pili-rkmpp-probe" "$patch/pili-mpv-probe"
timeout -k 2 25 "$patch/pili-rkmpp-probe" "$patch/mpp-smoke.mp4"
timeout -k 2 25 "$patch/pili-mpv-probe" "$patch/mpp-smoke.mp4"
