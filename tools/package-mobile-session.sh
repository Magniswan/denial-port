#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
pkg=$root/../downloads/LocalSend-1.19.0-linux-arm-64.deb
echo "8a54f1dc0f70ef4d9fa3037a29e8713d5580c461675fae9a5ba59b39010513c3  $pkg" | sha256sum -c -
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
dpkg-deb -x "$pkg" "$tmp"
out=$root/dist/mobile-session
mkdir -p "$out"
tar -czf "$out/localsend.tar.gz" -C "$tmp/opt" localsend_app
for script in desktop-app.sh desktop-runtime.sh audio-runtime.sh pen-hardware.sh; do
    sh -n "$root/amr/$script"
    cp "$root/amr/$script" "$out/"
done
cp "$root/tools/apply-mobile-session.sh" "$out/"
cp "$root/dist/deniald-panel-candidate" "$out/deniald"
cp "$root/dist/denial-shell-linux-candidate.so" "$out/denial-shell-aot.so"
cd "$out"
sha256sum *.sh *.so deniald localsend.tar.gz >SHA256SUMS
