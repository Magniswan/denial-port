#!/bin/sh
set -eu
cli=$1 package=$2
dir=$(dirname "$package")
# Let the launcher close before asking Falcon to replace its running slot.
sleep 2
if ! "$cli" install "$package" >"$dir/result.log" 2>&1 ||
    ! grep -Eq '"ret"[[:space:]]*:[[:space:]]*0[[:space:]]*[,}]' "$dir/result.log"; then
    echo 'Falcon 安装启动器失败，请重新检查更新' >"$dir/failed"
    exit 1
fi
rm -f "$package" "$dir/failed"
"$cli" start 8001779591038452 index
