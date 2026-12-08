#!/bin/sh
set -eu
patch=$1
root=/userdisk/denial
test "$(uname -m)" = aarch64
test "$(uname -r)" = 5.10.160
grep -q 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible
(cd "$patch" && sha256sum -c SHA256SUMS)
release=$(readlink -f "$root/current")
case "$release" in "$root"/releases/*) ;; *) exit 93 ;; esac
grep -q 'denial-pen-shell' "$release/run-denial.sh"
libs=$release/runtime/system/usr/lib/aarch64-linux-gnu
flutter=$release/runtime/denial/usr/lib/denial/flutter
timeout -k 2 45 "$libs/ld-linux-aarch64.so.1" --inhibit-cache \
    --library-path "$libs:$release/runtime/system/lib/aarch64-linux-gnu" "$release/aot-check" \
    "$flutter/lib/libflutter_engine.so" "$patch/denial-shell-aot.so" \
    "$flutter/data/flutter_assets" "$flutter/data/icudtl.dat"
backup=$root/backups/keyboard-polish-20261205
mkdir -p "$backup"
[ -e "$backup/denial-shell-aot.so" ] || cp -p "$release/denial-shell-aot.so" "$backup/denial-shell-aot.so"
if [ -f "$patch/desktop-runtime.sh" ]; then
    [ -e "$backup/desktop-runtime.sh" ] || cp -p "$release/desktop-runtime.sh" "$backup/desktop-runtime.sh"
    cp "$patch/desktop-runtime.sh" "$release/desktop-runtime.sh.next"
    mv "$release/desktop-runtime.sh.next" "$release/desktop-runtime.sh"
fi
dictionary=$release/desktop-apps/share/pen-keyboard
mkdir -p "$dictionary" "$release/shell-fonts"
if [ -f "$dictionary/pinyin.tsv" ] && [ ! -e "$backup/pinyin.tsv" ]; then
    cp -p "$dictionary/pinyin.tsv" "$backup/pinyin.tsv"
fi
if [ -f "$release/shell-fonts/MaterialIcons-Regular.otf" ] && [ ! -e "$backup/MaterialIcons-Regular.otf" ]; then
    cp -p "$release/shell-fonts/MaterialIcons-Regular.otf" "$backup/MaterialIcons-Regular.otf"
fi
cp "$patch/denial-shell-aot.so" "$release/denial-shell-aot.so.next"
mv "$release/denial-shell-aot.so.next" "$release/denial-shell-aot.so"
cp "$patch/pinyin.tsv" "$dictionary/pinyin.tsv.next"
mv "$dictionary/pinyin.tsv.next" "$dictionary/pinyin.tsv"
for name in pinyin-completions.tsv pinyin-LICENSE.txt pinyin-AUTHORS.txt pinyin-source.json; do
    cp "$patch/$name" "$dictionary/$name"
done
cp "$patch/MaterialIcons-Regular.otf" "$release/shell-fonts/MaterialIcons-Regular.otf.next"
mv "$release/shell-fonts/MaterialIcons-Regular.otf.next" "$release/shell-fonts/MaterialIcons-Regular.otf"
cp "$patch/MaterialIcons_LICENSE.txt" "$release/shell-fonts/MaterialIcons_LICENSE.txt"
cp "$patch/shell-input-build.json" "$release/keyboard-build.json"
(
    cd "$release"
    tr -d '\r' <files.sha256 | while read -r old name; do sha256sum "$name"; done >files.next
    for name in desktop-apps/share/pen-keyboard/pinyin.tsv desktop-apps/share/pen-keyboard/pinyin-completions.tsv shell-fonts/MaterialIcons-Regular.otf; do
        if ! awk -v target="$name" '$2 == target { found=1 } END { exit !found }' files.next; then sha256sum "$name" >>files.next; fi
    done
    mv files.next files.sha256
    sha256sum -c files.sha256 >/dev/null
)
sync
echo 'Keyboard shell and dictionary updated. Restart the Denial session to activate.'
