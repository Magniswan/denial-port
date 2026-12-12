#!/bin/sh
set -eu
umask 077
cli=$1 package=$2
dir=$(dirname "$package")
root=$(dirname "$dir")
fail() {
    echo "$1" >"$dir/failed.$$"
    mv -f "$dir/failed.$$" "$dir/failed"
    exit "$2"
}
# Orange's BusyBox flock supports -n but not -w. The parent still owns
# install.lock until it finishes handing the verified package to us.
wait_lock() {
    remaining=30
    until flock -n "$1"; do
        [ "$remaining" -gt 0 ] || return 1
        sleep 1
        remaining=$((remaining - 1))
    done
}
exec 8>"$root/install.lock"
wait_lock 8 || fail '另一项任务阻止了更新，请重试' 75
exec 9>"$root/launch.lock"
wait_lock 9 || fail '启动器正忙，请退出桌面后重试更新启动器' 75
# Let the launcher close before asking Falcon to replace its running slot.
sleep 2
# Keep the locks in this shell only. Firmware helpers may outlive the CLI.
if ! "$cli" install "$package" 8>&- 9>&- >"$dir/result.log" 2>&1 ||
    ! grep -Eq '"ret"[[:space:]]*:[[:space:]]*0[[:space:]]*[,}]' "$dir/result.log"; then
    fail 'Falcon 安装启动器失败，请重新检查更新' 1
fi
touch "$dir/installed"
rm -f "$package" "$dir/failed"
exec 8>&-
exec 9>&-
"$cli" start 8001779591038452 index
