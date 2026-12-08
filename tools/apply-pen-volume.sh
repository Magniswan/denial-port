#!/bin/sh
set -eu
patch=$1
root=/userdisk/denial
grep -q 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible
(cd "$patch" && sha256sum -c SHA256SUMS)
release=$(readlink -f "$root/current")
case "$release" in "$root"/releases/*) ;; *) exit 93 ;; esac
backup=$root/backups/pen-volume-20261205
mkdir -p "$backup"
for name in deniald pen-system-volume.sh pen-speaker-volume.tsv audio-runtime.sh desktop-runtime.sh run-denial.sh; do
    if cmp -s "$patch/$name" "$release/$name"; then continue; fi
    if [ -e "$release/$name" ] && [ ! -e "$backup/$name" ]; then cp -p "$release/$name" "$backup/$name"; fi
    cp "$patch/$name" "$release/$name.next"
    chmod 700 "$release/$name.next"
    mv "$release/$name.next" "$release/$name"
done
(
    cd "$release"
    tr -d '\r' <files.sha256 | while read -r old name; do sha256sum "$name"; done >files.next
    for name in pen-system-volume.sh pen-speaker-volume.tsv; do
        if ! awk -v name="$name" '$2 == name { found=1 } END { exit !found }' files.next; then sha256sum "$name" >>files.next; fi
    done
    mv files.next files.sha256
    sha256sum -c files.sha256 >/dev/null
)
sync
echo 'NATIVE_VOLUME_APPLIED; restart Denial to activate'
