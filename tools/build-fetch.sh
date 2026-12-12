#!/bin/sh
set -eu
out=$1
src=$(CDPATH= cd -- "$(dirname "$0")/../amr/downloader" && pwd)
go=${GO:-$(command -v go || echo /opt/denial-go1255/go/bin/go)}
CGO_ENABLED=0 GOOS=linux GOARCH=${2:-arm64} "$go" build -trimpath -ldflags='-s -w' -o "$out/denial-fetch" "$src/main.go" "$src/diagnostics.go" "$src/management.go" "$src/assist.go"
cat /usr/share/ca-certificates/mozilla/*.crt >"$out/ca.pem"
