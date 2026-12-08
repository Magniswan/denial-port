#!/bin/sh
set -eu
patch=$1
root=/userdisk/denial
test "$(uname -m)" = aarch64
test "$(uname -r)" = 5.10.160
grep -q 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible
sh "$patch/check-pili-media-device.sh" "$patch" >"$root/run/pili-media-preflight.log" 2>&1
grep -q 'MPP_FIRST_FRAME.*format=drm_prime' "$root/run/pili-media-preflight.log"
grep -q 'MPV_HWDEC_CURRENT=rkmpp-copy VIDEO_TIME=' "$root/run/pili-media-preflight.log"
release=$(readlink -f "$root/current")
case "$release" in "$root"/releases/*) ;; *) exit 93 ;; esac
bundle=$release/desktop-apps/opt/piliplus
backup=$root/backups/pili-media-20261205
mkdir -p "$backup" "$bundle/rk-codecs"
[ -e "$backup/libapp.so" ] || cp -p "$bundle/lib/libapp.so" "$backup/libapp.so"
[ -e "$backup/desktop-app.sh" ] || cp -p "$release/desktop-app.sh" "$backup/desktop-app.sh"
for name in audio-runtime.sh run-denial.sh desktop-runtime.sh pen-system-volume.sh pen-speaker-volume.tsv deniald; do
    if cmp -s "$patch/$name" "$release/$name"; then continue; fi
    if [ -e "$release/$name" ] && [ ! -e "$backup/$name" ]; then cp -p "$release/$name" "$backup/$name"; fi
    cp "$patch/$name" "$release/$name.next"
    chmod 700 "$release/$name.next"
    mv "$release/$name.next" "$release/$name"
done
if [ -d "$bundle/rk-codecs" ] && [ ! -e "$backup/codec-selection.txt" ]; then
    ls "$bundle/rk-codecs" >"$backup/codec-selection.txt"
fi
for name in libavcodec.so.59 libavutil.so.57 librockchip_mpp.so.1; do
    cp "$patch/$name" "$bundle/rk-codecs/$name.next"
    mv "$bundle/rk-codecs/$name.next" "$bundle/rk-codecs/$name"
done
cp "$patch/libapp.so" "$bundle/lib/libapp.so.next"
mv "$bundle/lib/libapp.so.next" "$bundle/lib/libapp.so"
cp "$patch/desktop-app.sh" "$release/desktop-app.sh.next"
chmod 700 "$release/desktop-app.sh.next"
mv "$release/desktop-app.sh.next" "$release/desktop-app.sh"
cp "$patch/pili-media-build.json" "$release/pili-media-build.json"
(
    cd "$release"
    tr -d '\r' <files.sha256 | while read -r old name; do sha256sum "$name"; done >files.next
    for name in pen-system-volume.sh pen-speaker-volume.tsv desktop-apps/opt/piliplus/lib/libapp.so desktop-apps/opt/piliplus/rk-codecs/libavcodec.so.59 desktop-apps/opt/piliplus/rk-codecs/libavutil.so.57 desktop-apps/opt/piliplus/rk-codecs/librockchip_mpp.so.1; do
        if ! awk -v target="$name" '$2 == target { found=1 } END { exit !found }' files.next; then sha256sum "$name" >>files.next; fi
    done
    mv files.next files.sha256
    sha256sum -c files.sha256 >/dev/null
)
sync
echo 'PILIPLUS_MEDIA_APPLIED; restart Denial and PiliPlus to activate'
