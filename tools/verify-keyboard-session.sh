#!/bin/sh
set -eu
root=/userdisk/denial
release=$(readlink -f "$root/current")
inode=$(stat -c %i "$release/denial-shell-aot.so")
found=
for process in /proc/[0-9]*; do
    [ -r "$process/maps" ] || continue
    if tr '\000' '\n' <"$process/cmdline" 2>/dev/null | grep -Fxq "$release/deniald" &&
       awk -v inode="$inode" '$5 == inode && /denial-shell-aot.so/ { found=1 } END { exit !found }' "$process/maps"; then
        found=${process##*/}
        break
    fi
done
[ -n "$found" ] || { echo 'No compositor maps the selected keyboard shell'; exit 1; }
echo "ACTIVE_KEYBOARD_COMPOSITOR=$found INODE=$inode"
sha256sum "$release/denial-shell-aot.so" "$release/desktop-apps/share/pen-keyboard/pinyin.tsv" "$release/desktop-apps/share/pen-keyboard/pinyin-completions.tsv"
grep 'libflutter_engine.so' "/proc/$found/maps" | awk '{print $NF}' | sort -u
tr '\000' '\n' <"/proc/$found/environ" | grep -E '^(XCOMPOSEFILE|DENIAL_OSK_PINYIN|DENIAL_ON_DEMAND_KEYBOARD)='
if grep -q 'xkbcommon: ERROR' "$root/latest.log"; then
    echo 'Compose errors remain in the current session log'; exit 2
fi
grep -E 'started Rust Flutter|text_prediction' "$root/latest.log" | tail -n 3
