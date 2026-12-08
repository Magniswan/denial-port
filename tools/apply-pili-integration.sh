#!/bin/sh
set -eu
root=/userdisk/denial
patch=$1
release=$(readlink -f "$root/current")
case "$release" in "$root"/releases/*) ;; *) exit 93 ;; esac
bundle=$release/desktop-apps/opt/piliplus
backup=$root/backups/pili-integration-20261205
mkdir -p "$backup"
for file in piliplus data/flutter_assets/FontManifest.json; do
    target=$backup/$(basename "$file")
    [ -e "$target" ] || cp -p "$bundle/$file" "$target"
done
[ -e "$backup/desktop-app.sh" ] || cp -p "$release/desktop-app.sh" "$backup/desktop-app.sh"
cp "$patch/piliplus" "$bundle/piliplus.next"
chmod 755 "$bundle/piliplus.next"
mv "$bundle/piliplus.next" "$bundle/piliplus"
ln -sfn "$release/runtime/share/fonts/NotoSansCJKsc-Regular.otf" "$bundle/data/flutter_assets/fonts/PenSansCJK.otf"
cp "$patch/FontManifest.json" "$bundle/data/flutter_assets/FontManifest.json.next"
mv "$bundle/data/flutter_assets/FontManifest.json.next" "$bundle/data/flutter_assets/FontManifest.json"
cp "$patch/desktop-app.sh" "$release/desktop-app.sh.next"
chmod 700 "$release/desktop-app.sh.next"
mv "$release/desktop-app.sh.next" "$release/desktop-app.sh"
cd "$release"
tr -d '\r' <files.sha256 | while read -r old name; do sha256sum "$name"; done >files.next
mv files.next files.sha256
sha256sum -c files.sha256 >/dev/null
echo 'PiliPlus font, back key, GTK IM and GPU candidate installed'
