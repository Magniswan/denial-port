#!/bin/sh
set -eu
root=/userdisk/denial
desktop=$(readlink -f "$root/current/desktop-apps")
case "$desktop" in "$root"/shared/desktop-*) ;; *) echo 'Unexpected desktop runtime' >&2; exit 1 ;; esac
(cd /tmp/denial-pili && sha256sum -c piliplus-arm64.sha256)
stage=$(mktemp -d "$root/.pili-install.XXXXXX")
gzip -dc /tmp/denial-pili/piliplus-arm64.tar.gz | tar -xf - -C "$stage"
# /tmp is RAM-backed on this firmware; free the verified transport archive.
rm -f /tmp/denial-pili/piliplus-arm64.tar.gz
test -x "$stage/piliplus/piliplus"
test -s "$stage/piliplus/lib/libapp.so"
if [ -d "$desktop/opt/piliplus" ]; then
    mv "$desktop/opt/piliplus" "$root/backups/piliplus-$(date +%s)"
fi
mkdir -p "$desktop/opt" "$root/data/applications" "$root/run/denial-bin"
mv "$stage/piliplus" "$desktop/opt/piliplus"
rmdir "$stage"
ln -sfn "$root/current/desktop-app.sh" "$root/run/denial-bin/piliplus"
cat >"$root/data/applications/piliplus.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=PiliPlus
Exec=$root/run/denial-bin/piliplus
TryExec=$root/run/denial-bin/piliplus
Icon=$desktop/opt/piliplus/icon.png
StartupWMClass=com.example.piliplus
Categories=AudioVideo;Video;
EOF
echo "Installed directory: $desktop/opt/piliplus"
