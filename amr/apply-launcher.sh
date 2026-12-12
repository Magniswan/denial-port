#!/bin/sh
set -eu
cli=$1 package=$2
dir=$(dirname "$package")
root=$(dirname "$dir")
exec 8>"$root/install.lock"
flock -w 30 8 || { echo '另一项任务阻止了更新，请重试' >"$dir/failed"; exit 75; }
exec 9>"$root/launch.lock"
flock -w 30 9 || { echo '请退出桌面后重试更新启动器' >"$dir/failed"; exit 75; }
# Let the launcher close before asking Falcon to replace its running slot.
sleep 2
if ! "$cli" install "$package" >"$dir/result.log" 2>&1 ||
    ! grep -Eq '"ret"[[:space:]]*:[[:space:]]*0[[:space:]]*[,}]' "$dir/result.log"; then
    echo 'Falcon 安装启动器失败，请重新检查更新' >"$dir/failed"
    exit 1
fi
rm -f "$package" "$dir/failed"
exec 8>&-
exec 9>&-
"$cli" start 8001779591038452 index
