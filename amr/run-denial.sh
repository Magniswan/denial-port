#!/bin/sh
set -eu
set -o pipefail
umask 077

assets=$1
state=$2
mode=$3
runtime=$state/denial-0.6.9

test "$(uname -m)" = aarch64 || { echo 'Denial 需要 ARM64'; exit 1; }

# The AMR contains the runtime as one archive to retain Debian symlinks and modes.
if [ ! -x "$runtime/tools/engine-check" ]; then
    stage=$(mktemp -d "$state/install.XXXXXX")
    cleanup() { rm -rf -- "$stage"; }
    trap cleanup EXIT
    trap 'exit 143' TERM
    trap 'exit 130' INT
    gzip -dc "$assets/denial-runtime.tar.gz" | tar -xf - -C "$stage"
    test -x "$stage/runtime/tools/engine-check"
    test -x "$stage/runtime/denial/usr/bin/deniald"
    mv "$stage/runtime" "$runtime"
    cleanup
    trap - EXIT TERM INT
fi

system=$runtime/system
libs=$system/usr/lib/aarch64-linux-gnu
loader=$libs/ld-linux-aarch64.so.1
library_path=$libs:$system/lib/aarch64-linux-gnu
bundle=$runtime/denial/usr/lib/denial/flutter
denial=$runtime/denial/usr/bin/deniald
export LD_LIBRARY_PATH=
unset LD_PRELOAD LD_AUDIT

probe() {
    "$loader" --inhibit-cache --library-path "$library_path" "$denial" --version
    "$loader" --inhibit-cache --library-path "$library_path" \
        "$runtime/tools/engine-check" "$bundle/lib/libflutter_engine.so"
    echo 'Denial ARM64 运行环境检查通过'
}
if [ "$mode" = probe ]; then
    probe
    exit 0
fi

card=
for connector in /sys/class/drm/card[0-9]*-*/status; do
    [ -r "$connector" ] || continue
    read -r status < "$connector"
    [ "$status" = connected ] || continue
    node=${connector%/*}
    node=${node##*/}
    node=/dev/dri/${node%%-*}
    [ -c "$node" ] || continue
    if [ -n "$card" ] && [ "$card" != "$node" ]; then
        echo '检测到多个显示设备，无法自动选择'
        exit 1
    fi
    card=$node
done
if [ -z "$card" ]; then
    echo '未检测到已连接的 DRM 显示设备'
    exit 1
fi

if [ "$mode" = desktop ]; then
    probe
    exec "$assets/display-session" /bin/sh "$assets/run-denial.sh" "$assets" "$state" session
fi
test "$mode" = session
test -n "$DENIAL_SESSION_READY" && test -n "$DENIAL_SESSION_RELEASED"

export HOME=$state
export XDG_CONFIG_HOME=$state/config
export XDG_CACHE_HOME=$state/cache
export XDG_DATA_HOME=$state/data
export XDG_RUNTIME_DIR=$state/run
mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_RUNTIME_DIR"
if [ ! -e "$XDG_DATA_HOME/fonts" ]; then
    ln -s "$runtime/share/fonts" "$XDG_DATA_HOME/fonts"
fi
export XKB_CONFIG_ROOT=$system/usr/share/X11/xkb
export FONTCONFIG_FILE=$assets/fonts.conf
export LIBGL_DRIVERS_PATH=$libs/dri
export __EGL_VENDOR_LIBRARY_FILENAMES=$system/usr/share/glvnd/egl_vendor.d/50_mesa.json
export DENIAL_NO_VULKAN=1
export NO_COLOR=1
export LIBSEAT_BACKEND=${LIBSEAT_BACKEND:-builtin}
export SEATD_VTBOUND=0
unset DISPLAY WAYLAND_DISPLAY
if [ ! -c /dev/mali0 ]; then
    export LIBGL_ALWAYS_SOFTWARE=1
fi

: >"$DENIAL_SESSION_READY"
while [ ! -f "$DENIAL_SESSION_RELEASED" ]; do sleep 0.1; done

clients=/sys/kernel/debug/dri/${card##*/card}/clients
if [ -r "$clients" ] && awk '$4 == "y" { found = 1 } END { exit !found }' "$clients"; then
    echo 'DRM master 未释放，正在恢复词典笔界面'
    exit 1
fi

# Validate an atomic commit without changing scanout before opening the desktop.
if ! timeout --foreground -k 2 8 "$loader" --inhibit-cache --library-path "$library_path" \
    "$denial" --device "$card" --commit-seconds 0 --no-xwayland --no-polkit-agent; then
    echo 'DRM 原子提交检查失败，正在恢复词典笔界面'
    exit 1
fi
exec "$loader" --inhibit-cache --library-path "$library_path" \
    "$denial" --device "$card" --wayland --no-xwayland --no-polkit-agent \
    --flutter-bundle "$bundle"
