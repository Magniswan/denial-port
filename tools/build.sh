#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
downloads=${PEN_PORT_DOWNLOADS:-$root/../downloads}
compiler=${PEN_PORT_CC:-/mnt/d/CodexWork/flutter-rk3562/tools/aarch64--glibc--stable-2018.11-1/bin/aarch64-buildroot-linux-gnu-gcc}
out=$root/dist/runtime
test -s "$downloads/pilot-arm64/inventory.tsv"
stage=$(mktemp -d "$root/.stage.XXXXXX")
cleanup() { rm -r -- "$stage"; }
trap cleanup EXIT
mkdir -p "$stage/denial" "$stage/system" "$stage/tools" "$stage/share/fonts"

extract() {
  sha=$1
  package=$2
  target=$3
  printf '%s  %s\n' "$sha" "$package" | sha256sum -c --status -
  dpkg-deb -x "$package" "$target"
}

extract 1f0973828f00851effab916614cb4a22d1cf4c30b91db420d35ea1a830e22914 \
   "$downloads/denial_0.6.9-1_arm64.deb" "$stage/denial"
extract 552105f44193240534deec3ab4b820cd6e0269965e02a89cf3f651ce80361f16 \
   "$downloads/denial-flutter-engine_0.6.9-1_arm64.deb" "$stage/denial"
extract 0966fc3da1a26cc57647c68b5736f791b6e7eb498173a7993f63b6c89b4ed4f5 \
   "$downloads/libc6_2.41-12+deb13u5_arm64.deb" "$stage/system"

tab=$(printf '\t')
while IFS="$tab" read -r name version sha file; do
  case "$name" in
    libpython*) continue ;;
    lib*|seatd|xkb-data|gcc-12-base|zlib1g)
      extract "$sha" "$downloads/pilot-arm64/$file" "$stage/system"
      printf '%s\t%s\t%s\t%s\n' "$name" "$version" "$sha" "$file" >>"$stage/system-inventory.tsv"
      ;;
  esac
done <"$downloads/pilot-arm64/inventory.tsv"
cp "$downloads/NotoSansCJKsc-Regular.otf" "$stage/share/fonts/"
cp "$downloads/noto-cjk-LICENSE" "$stage/share/"
sh "$root/tools/stage-emoji-font.sh" "$stage" "$downloads"
cp "$root/tools/probe.sh" "$stage/tools/"
"$compiler" -O2 -Wall -Wextra -Werror "$root/tools/engine-check.c" -ldl -o "$stage/tools/engine-check"

for file in "$stage/denial/usr/bin/deniald" \
            "$stage/denial/usr/lib/denial/flutter/lib/libflutter_engine.so" \
            "$stage/denial/usr/lib/denial/flutter/lib/libapp.so"; do
   LC_ALL=C readelf -h "$file" | grep -q 'Machine:.*AArch64'
done
mkdir -p "$out"
cp -a "$stage/." "$out/"
printf 'Staged official Denial and private ARM64 runtime in %s\n' "$out"
