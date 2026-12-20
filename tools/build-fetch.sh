#!/bin/sh
set -eu
out=$(cd "$1" && pwd)
src=$(CDPATH= cd -- "$(dirname "$0")/../amr/downloader" && pwd)
go=${GO:-$(command -v go || echo /opt/denial-go1255/go/bin/go)}
# Bundle the same pure Go RFC 8878 reader as the local toolchain. No CGO,
# target zstd binary, network dependency or import of an internal Go package.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
goroot=$("$go" env GOROOT)
mkdir "$tmp/zstd"
cp "$goroot"/src/internal/zstd/*.go "$tmp/zstd/"
cp "$goroot/LICENSE" "$out/go-LICENSE"
cp "$src"/main.go "$src"/diagnostics.go "$src"/management.go "$src"/assist.go "$tmp/"
cd "$tmp"
printf 'module denial.local/fetch\n\ngo 1.23\n' >go.mod
cat >reader.go <<'EOF'
package main
import ("io"; "denial.local/fetch/zstd")
func init() { zstdReader = func(r io.Reader) io.Reader { return zstd.NewReader(r) } }
EOF
# ORIGIN 可覆盖目录服务地址（自建镜像 / 本机测试）；缺省沿用源码里的默认值。
ldflags='-s -w'
[ -n "${ORIGIN:-}" ] && ldflags="$ldflags -X main.origin=$ORIGIN"
GOWORK=off CGO_ENABLED=0 GOOS=linux GOARCH=${2:-arm64} "$go" build -trimpath -ldflags="$ldflags" -o "$out/denial-fetch" .
cat /usr/share/ca-certificates/mozilla/*.crt >"$out/ca.pem"
