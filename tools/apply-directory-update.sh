#!/bin/sh
set -eu
patch=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
test "$(uname -m)" = aarch64 && test "$(uname -r)" = 5.10.160
tr '\000' '\n' </proc/device-tree/compatible | grep -Fx rockchip,rk3562-orange-v10 >/dev/null
(cd "$patch" && sha256sum -c SHA256SUMS)
sh "$patch/apply-pili-device-patch.sh" "$patch"
sh "$patch/repair-launcher-md5.sh" "$patch"
touch /userdisk/denial/use-installed-release
sync
echo 'Directory update applied; no AMR was generated or installed'
