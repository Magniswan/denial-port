#!/bin/sh
# build-launcher-linux.sh —— 在 Linux 上构建 Falcon 启动器 AMR
#
# tools/build-launcher.ps1 的 Linux 等价实现：不依赖 PowerShell、WSL 与 Windows
# 路径映射，直接用交叉编译器与 Falcon CLI 出包。CI 与本地服务器都可以跑。
#
# 环境变量（必填两项）：
#   CC            aarch64 交叉编译器，例如 aarch64-buildroot-linux-gnu-gcc
#   SDK_INCLUDE   iot-miniapp-sdk 的 include 目录（含 jsmodules/JSCModuleExtension.h）
# 可选：
#   ORIGIN        覆盖目录服务地址（自建镜像/本机测试），透传给下载器
#   ICON          96x96 图标 PNG；缺省生成占位图
#   FALCON_CLI    Falcon CLI 可执行名或路径（默认 aiot-cli）
#   LAUNCHER_ABI  默认 falcon-aarch64-glibc
#   OUT           产物目录（默认 <repo>/dist）
#   STAGE         复用已有暂存目录（调试用；缺省新建）
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
project=$root/amr
abi_id=${LAUNCHER_ABI:-falcon-aarch64-glibc}
abi_path=$root/catalog/launcher-abis/$abi_id.json
out=${OUT:-$root/dist}
cli=${FALCON_CLI:-aiot-cli}

test -n "${CC:-}" || { echo "缺少 CC（aarch64 交叉编译器）" >&2; exit 2; }
test -n "${SDK_INCLUDE:-}" || { echo "缺少 SDK_INCLUDE（SDK 的 include 目录）" >&2; exit 2; }
test -f "$SDK_INCLUDE/jsmodules/JSCModuleExtension.h" || {
    echo "SDK_INCLUDE 里没有 jsmodules/JSCModuleExtension.h：$SDK_INCLUDE" >&2; exit 2; }

version=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["version"])' "$project/package.json")
appid=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["appid"])' "$project/package.json")
install_root=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["installRoot"])' "$abi_path")
case $abi_id in falcon-aarch64-glibc) ;; *) out=$out/launchers/$abi_id ;; esac

stage=${STAGE:-$root/build/installer-$version-manual}
rm -rf "$stage"
mkdir -p "$stage/assets" "$stage/libs" "$out"

# ---- 暂存：源码、配置与安装脚本（与 ps1 顺序一致）----
cp -R "$project/src" "$stage/src"
cp "$root/catalog/changelog.json" "$stage/src/changelog.json"
cp "$project/package.json" "$stage/package.json"
printf 'DENIAL_INSTALL_ROOT=%s\n' "$install_root" >"$stage/assets/install-profile.conf"
python3 "$root/catalog/profile_catalog.py" "$abi_id" "$stage/assets/profiles.json" --framework-only
printf '%s' "$abi_id" >"$stage/assets/launcher-abi"
printf '%s' "$version" >"$stage/assets/launcher-version"
cp "$project/framework-launcher.sh" "$stage/assets/install-denial.sh"
cp "$project/install-online.sh" "$project/apply-launcher.sh" "$stage/assets/"

# ---- 图标：96x96 ----
if [ -n "${ICON:-}" ] && [ -f "$ICON" ]; then
    cp "$ICON" "$stage/icon.png"
else
    python3 - "$stage/icon.png" <<'PYEOF'
import struct, sys, zlib
W = H = 96
rows = []
r = 18
for y in range(H):
    row = bytearray([0])
    for x in range(W):
        dx, dy = min(x, W-1-x), min(y, H-1-y)
        inside = not (dx < r and dy < r and (r-dx)**2 + (r-dy)**2 > r*r)
        bar = (26 <= y <= 34 or 43 <= y <= 51 or 60 <= y <= 68) and 22 <= x <= 74
        col = (255, 255, 255) if bar else ((90, 70, 200) if inside else (0, 0, 0))
        row += bytes([col[0], col[1], col[2], 255 if inside else 0])
    rows.append(bytes(row))
raw = b"".join(rows)
def chunk(t, d):
    return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t+d) & 0xffffffff)
png = (b"\x89PNG\r\n\x1a\n"
       + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 6, 0, 0, 0))
       + chunk(b"IDAT", zlib.compress(raw, 9))
       + chunk(b"IEND", b""))
open(sys.argv[1], "wb").write(png)
PYEOF
fi

# ---- 原生桥 ----
"$CC" -std=gnu11 -O2 -Wall -Wextra -Werror -Wno-unused-parameter \
    -Wno-cast-function-type -fPIC -fvisibility=hidden -shared -s \
    -I "$SDK_INCLUDE" "$project/jsapi.c" -o "$stage/libs/libjsapi_denial_port.so"

# ---- 下载器（Go，随 ORIGIN 打进去）----
ORIGIN=${ORIGIN:-} sh "$root/tools/build-fetch.sh" "$stage/assets" arm64

# ---- Falcon CLI 打包 ----
artifact="$appid.$(printf '%s' "$version" | tr . _).amr"
( cd "$stage" && "$cli" -c -q -p )
test -f "$stage/$artifact" || { echo "CLI 没有产出 $artifact" >&2; exit 1; }
python3 "$root/tools/check-online-amr.py" "$stage/$artifact" "$project/package.json" "$abi_path"
cp "$stage/$artifact" "$out/$artifact"

echo "OK  $out/$artifact"
sha256sum "$out/$artifact" | awk '{print "sha256", $1}'
