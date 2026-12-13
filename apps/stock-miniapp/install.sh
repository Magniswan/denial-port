#!/bin/bash
set -eu
cd "$(dirname "$0")"
if ! command -v adb >/dev/null; then
    command -v adb.exe >/dev/null
    adb() { adb.exe "$@"; }
fi
out=../../build/stock-miniapp
base=/userdisk/denial/stock-miniapp
entry=/userdisk/denial/data/applications/pen.stock.desktop
adb shell 'test -x /userdisk/denial/current/display-session && grep -aq rockchip,rk3562-orange-v10 /proc/device-tree/compatible && sha256sum /usr/lib/libfalcon.so' |
    grep -q '^2baaeac4c3cd6d6b990a5694431a367d8946d6ce7631a6929e92de5d64f0f4f4 '
adb shell "mkdir -p $base /userdisk/denial/data/applications && chmod 700 $base"
for file in "$out/stock-window" "$out/falcon-window.so" launch.sh stock.svg; do
    adb push "$file" "$base/${file##*/}.next"
done
adb shell "cd $base && chmod 700 stock-window.next falcon-window.so.next launch.sh.next && chmod 600 stock.svg.next && for name in stock-window falcon-window.so launch.sh stock.svg; do mv -f \"\$name.next\" \"\$name\" || exit 1; done"
adb push pen.stock.desktop "$entry.next"
adb shell "chmod 600 $entry.next && mv -f $entry.next $entry"
