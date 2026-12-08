#!/bin/sh
# User-requested retirement of the ordinary demo applications, with backups.
set -eu
root=/userdisk/denial
desktop=$(readlink -f "$root/current/desktop-apps")
case "$desktop" in "$root"/shared/desktop-*) ;; *) echo 'Unexpected desktop runtime' >&2; exit 1 ;; esac
backup=$root/backups/ordinary-apps-20261205
mkdir -p "$backup/bundles" "$backup/launchers" "$backup/config"
for name in config/denia-home/layout.json config/denial/settings.json; do
    [ ! -f "$root/$name" ] || [ -e "$backup/config/${name##*/}" ] || cp -p "$root/$name" "$backup/config/"
done
# The keyboard uses this dictionary independently of the Notes application.
if [ -r "$desktop/opt/pen-notes/data/flutter_assets/assets/pinyin.tsv" ]; then
    mkdir -p "$desktop/share/pen-keyboard"
    cp -p "$desktop/opt/pen-notes/data/flutter_assets/assets/pinyin.tsv" "$desktop/share/pen-keyboard/pinyin.tsv"
fi
for relative in opt/localsend_app usr/lib/kruftle opt/pen-notes; do
    if [ -d "$desktop/$relative" ]; then
        test ! -e "$backup/bundles/${relative##*/}"
        mv "$desktop/$relative" "$backup/bundles/"
    fi
done
for directory in "$root/data/applications" "$desktop/usr/share/applications"; do
    for id in localsend_app com.dizitart.kruftle pen.notes yad-icon-browser; do
        if [ -f "$directory/$id.desktop" ]; then
            parent=${directory##*/}
            [ "$directory" != "$root/data/applications" ] || parent=user
            mkdir -p "$backup/launchers/$parent"
            [ -e "$backup/launchers/$parent/$id.desktop" ] || \
                mv "$directory/$id.desktop" "$backup/launchers/$parent/"
        fi
    done
done
echo "Retired LocalSend, Kruftle and Notes. Backup: $backup"
