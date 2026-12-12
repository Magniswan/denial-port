#!/bin/sh
set -eu
out=$1
src=$(CDPATH= cd -- "$(dirname "$0")/../amr/downloader" && pwd)
go=${GO:-$(command -v go || echo /opt/denial-go1255/go/bin/go)}
# ORIGIN 可覆盖目录服务地址（自建镜像 / 本机测试）；缺省沿用源码里的默认值。
ldflags='-s -w'
[ -n "${ORIGIN:-}" ] && ldflags="$ldflags -X main.origin=$ORIGIN"
CGO_ENABLED=0 GOOS=linux GOARCH=${2:-arm64} "$go" build -trimpath -ldflags="$ldflags" -o "$out/denial-fetch" "$src/main.go" "$src/diagnostics.go" "$src/management.go" "$src/assist.go"
cat /usr/share/ca-certificates/mozilla/*.crt >"$out/ca.pem"
