#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
runtime=$1
downloads=${2:-${PEN_PORT_DOWNLOADS:-$root/../downloads}}
package=$downloads/fonts-noto-color-emoji_2.047-0ubuntu0.24.04.1_all.deb
digest=b102b62ce6a7313315223cff5e052bdf8fc0ad162c9e961ce0dc2202bc139ce2
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
if [ ! -f "$package" ]; then
    url=https://archive.ubuntu.com/ubuntu/pool/main/f/fonts-noto-color-emoji
    curl -fLsS "$url/${package##*/}" -o "$stage/${package##*/}"
    package=$stage/${package##*/}
fi
printf '%s  %s\n' "$digest" "$package" | sha256sum -c --status -
dpkg-deb -x "$package" "$stage/extracted"
install -D -m644 "$stage/extracted/usr/share/fonts/truetype/noto/NotoColorEmoji.ttf" \
    "$runtime/share/fonts/NotoColorEmoji.ttf"
install -D -m644 "$stage/extracted/usr/share/doc/fonts-noto-color-emoji/copyright" \
    "$runtime/share/NotoColorEmoji-LICENSE"
