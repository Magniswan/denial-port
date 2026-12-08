#!/bin/sh
set -eu
root=/userdisk/denial
patch=${1:-/tmp/denial-pili}
release=$(readlink -f "$root/current")
case "$release" in "$root"/releases/*) ;; *) exit 93 ;; esac
bundle=$release/desktop-apps/opt/piliplus
test -f "$bundle/piliplus"
if [ -f "$patch/libavcodec.so.59" ]; then
    # Decode into DRM frames without creating a window or changing scanout.
    # Only select the new codec library once this actual device passes.
    chmod 755 "$patch/pili-rkmpp-probe"
    LD_LIBRARY_PATH="$patch:$bundle/lib:$release/desktop-apps/usr/lib/aarch64-linux-gnu:$release/desktop-apps/lib/aarch64-linux-gnu" \
        timeout -k 2 25 "$patch/pili-rkmpp-probe" "$patch/mpp-smoke.mp4"
fi
if [ -f "$patch/denial-shell-aot.so" ]; then
    libs=$release/runtime/system/usr/lib/aarch64-linux-gnu
    flutter=$release/runtime/denial/usr/lib/denial/flutter
    timeout -k 2 45 "$libs/ld-linux-aarch64.so.1" --inhibit-cache \
        --library-path "$libs:$release/runtime/system/lib/aarch64-linux-gnu" "$release/aot-check" \
        "$flutter/lib/libflutter_engine.so" "$patch/denial-shell-aot.so" \
        "$flutter/data/flutter_assets" "$flutter/data/icudtl.dat"
fi
if [ -f "$patch/MaterialIcons-Regular.otf" ]; then
    mkdir -p "$release/shell-fonts"
    cp "$patch/MaterialIcons-Regular.otf" "$release/shell-fonts/MaterialIcons-Regular.otf.next"
    mv -f "$release/shell-fonts/MaterialIcons-Regular.otf.next" "$release/shell-fonts/MaterialIcons-Regular.otf"
    cp "$patch/MaterialIcons_LICENSE.txt" "$release/shell-fonts/MaterialIcons_LICENSE.txt"
fi
mkdir -p "$bundle/alsa-lib"
mkdir -p "$bundle/bin"
cp "$patch/piliplus-xdg-user-dir.sh" "$bundle/bin/xdg-user-dir"
chmod 755 "$bundle/bin/xdg-user-dir"
cp "$patch/piliplus" "$bundle/piliplus.new"
chmod 755 "$bundle/piliplus.new"
mv -f "$bundle/piliplus.new" "$bundle/piliplus"
cp "$patch/libapp.so" "$bundle/lib/libapp.so.new"
mv -f "$bundle/lib/libapp.so.new" "$bundle/lib/libapp.so"
cp "$patch"/libasound_module_*_pulse.so "$bundle/alsa-lib/"
if [ -f "$patch/pili-FontManifest.json" ]; then
    ln -sfn "$release/runtime/share/fonts/NotoSansCJKsc-Regular.otf" "$bundle/data/flutter_assets/fonts/PenSansCJK.otf"
    cp "$patch/pili-FontManifest.json" "$bundle/data/flutter_assets/FontManifest.json.next"
    mv "$bundle/data/flutter_assets/FontManifest.json.next" "$bundle/data/flutter_assets/FontManifest.json"
fi
if [ -f "$patch/libavcodec.so.59" ]; then
    mkdir -p "$bundle/rk-codecs"
    for name in libavcodec.so.59 libavutil.so.57 librockchip_mpp.so.1; do
        cp "$patch/$name" "$bundle/rk-codecs/$name.next"
        mv "$bundle/rk-codecs/$name.next" "$bundle/rk-codecs/$name"
    done
fi
if [ -f "$patch/audio-runtime.sh" ]; then
    backup=$root/backups/pili-integration-20261205
    mkdir -p "$backup"
    for name in audio-runtime.sh run-denial.sh; do
        [ -e "$backup/release-$name" ] || cp -p "$release/$name" "$backup/release-$name"
    done
    cp "$patch/audio-runtime.sh" "$release/audio-runtime.sh.next"
    mv "$release/audio-runtime.sh.next" "$release/audio-runtime.sh"

fi
cp "$patch/desktop-app.sh" "$release/desktop-app.sh"
chmod 700 "$release/desktop-app.sh"
if [ -f "$patch/run-denial.sh" ]; then
    cp "$patch/run-denial.sh" "$release/run-denial.sh.next"
    chmod 700 "$release/run-denial.sh.next"
    mv -f "$release/run-denial.sh.next" "$release/run-denial.sh"
fi
if [ -f "$patch/denial-shell-aot.so" ]; then
    cp "$patch/denial-shell-aot.so" "$release/denial-shell-aot.so.next"
    mv -f "$release/denial-shell-aot.so.next" "$release/denial-shell-aot.so"
fi
(
    cd "$release"
    tr -d '\r' <files.sha256 | while read -r old name; do sha256sum "$name"; done >files.next
    if [ -f shell-fonts/MaterialIcons-Regular.otf ] && ! grep -q '  shell-fonts/MaterialIcons-Regular.otf$' files.next; then
        sha256sum shell-fonts/MaterialIcons-Regular.otf >>files.next
    fi
    mv files.next files.sha256
    sha256sum -c files.sha256 >/dev/null
)
echo 'Applied native window, directory and audio adaptations'
