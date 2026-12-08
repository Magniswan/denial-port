#!/bin/sh
# Install the mobile shell, native authentication and LocalSend in the existing independent installation.
set -eu
root=/userdisk/denial
patch=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
test "$(uname -m)" = aarch64 && test "$(uname -r)" = 5.10.160
grep -aq 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible
(cd "$patch" && sha256sum -c SHA256SUMS)
exec 9>"$root/install.lock"
flock -n 9 || exit 75
base=$(readlink -f "$root/current")
case "$base" in "$root"/releases/*) ;; *) exit 93 ;; esac
id=$(sha256sum "$patch/SHA256SUMS" | cut -c1-16)
release=$root/releases/mobile-$id
[ "$base" != "$release" ] || exit 0
stage=$(mktemp -d "$root/releases/.mobile.XXXXXX")
trap 'rm -rf "$stage"' EXIT
cp -a "$base/." "$stage/"
files='deniald denial-shell-aot.so audio-runtime.sh desktop-runtime.sh desktop-app.sh pen-hardware.sh'
for name in $files; do
    cp "$patch/$name" "$stage/$name"
    case "$name" in *.sh) sh -n "$stage/$name" ;; esac
done
chmod 700 "$stage/deniald" "$stage/desktop-app.sh" "$stage/pen-hardware.sh"
lib=$stage/runtime/system/usr/lib/aarch64-linux-gnu
flutter=$stage/runtime/denial/usr/lib/denial/flutter
"$lib/ld-linux-aarch64.so.1" --library-path "$lib:$stage/runtime/system/lib/aarch64-linux-gnu" "$stage/deniald" --version
timeout -k 2 45 "$lib/ld-linux-aarch64.so.1" --library-path "$lib:$stage/runtime/system/lib/aarch64-linux-gnu" "$stage/aot-check" \
    "$flutter/lib/libflutter_engine.so" "$stage/denial-shell-aot.so" "$flutter/data/flutter_assets" "$flutter/data/icudtl.dat"
(
    cd "$stage"
    awk -v targets="$files" 'BEGIN {n=split(targets,a," "); for(i=1;i<=n;i++) changed[a[i]]=1} {sub(/\r$/,""); if (!($2 in changed)) print}' files.sha256 >files.next
    sha256sum $files >>files.next
    mv files.next files.sha256
    sha256sum -c files.sha256 >/dev/null
)
desktop=$(readlink -f "$stage/desktop-apps")
case "$desktop" in "$root"/shared/desktop-*) ;; *) exit 93 ;; esac
if [ ! -d "$desktop/opt/localsend_app" ]; then
    mkdir "$stage/.localsend"
    gzip -dc "$patch/localsend.tar.gz" | tar -xf - -C "$stage/.localsend"
    test -x "$stage/.localsend/localsend_app/localsend_app"
    mv "$stage/.localsend/localsend_app" "$desktop/opt/localsend_app"
    rmdir "$stage/.localsend"
fi
test -x "$desktop/opt/localsend_app/localsend_app"
printf '%s\n' "$base" >"$stage/previous-release"
if [ ! -d "$release" ]; then mv "$stage" "$release"; fi
ln -s "$release" "$root/.mobile-current-$$"
mv -Tf "$root/.mobile-current-$$" "$root/current"
sync
echo "Selected $release"
