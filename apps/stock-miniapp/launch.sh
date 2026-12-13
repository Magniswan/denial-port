#!/bin/sh
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
runtime=/userdisk/denial/current/runtime/system
lib=$runtime/usr/lib/aarch64-linux-gnu
export XDG_RUNTIME_DIR=/userdisk/denial/run
export WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-wayland-1}
unset LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT
# Limit this adapter to the firmware whose display layout and evdev paths were tested.
grep -aq 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible || exit 11
[ "$(readlink -f /dev/input/by-path/hyn_ts)" = /dev/input/event4 ] || exit 12
[ "$(readlink -f /dev/input/by-path/adc-keys)" = /dev/input/event2 ] || exit 13
[ "$(sha256sum /usr/lib/libfalcon.so | cut -d ' ' -f1)" = 2baaeac4c3cd6d6b990a5694431a367d8946d6ce7631a6929e92de5d64f0f4f4 ] || exit 15
[ -x /usr/bin/miniapp ] && [ -d /oem/YoudaoDictPen/output ] || exit 16
if [ "${1:-}" = --check ]; then exit 0; fi
for pid in $(pidof miniapp || :); do
    [ ! -e "/proc/$pid/exe" ] || exit 0
done
pidof display-session >/dev/null || exit 10
[ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ] || exit 14
exec "$lib/ld-linux-aarch64.so.1" --inhibit-cache --library-path "$lib:$runtime/lib/aarch64-linux-gnu" "$base/stock-window" "$base/falcon-window.so" >/dev/null 2>"$XDG_RUNTIME_DIR/stock-window.log"
