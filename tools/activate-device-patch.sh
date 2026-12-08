#!/bin/sh
set -eu
root=/userdisk/denial
release=$root/releases/local-piliplus-20261205
test -f "$root/current/deniald"
test "$(readlink -f "$root/current")" != "$release"
if [ ! -d "$release" ]; then
    mkdir -p "$release"
    cp -a "$root/current/." "$release/"
fi
for name in deniald run-denial.sh desktop-runtime.sh desktop-app.sh; do
    test -s "/tmp/denial-patch/$name"
    cp "/tmp/denial-patch/$name" "$release/$name"
    chmod 700 "$release/$name"
done
cp /tmp/denial-patch/wayland-output-info "$release/wayland-output-info"
chmod 700 "$release/wayland-output-info"
printf 'Local directory patch 2026-12-05: firmware orientation, ordinary app retirement and PiliPlus adapter.\n' >"$release/local-patch.txt"
(
    cd "$release"
    tr -d '\r' <files.sha256 | while read -r old name; do sha256sum "$name"; done >files.next
    mv files.next files.sha256
    sha256sum -c files.sha256 >/dev/null
)
readlink "$root/current" >"$root/backups/ordinary-apps-20261205/previous-release"
ln -s "$release" "$root/.current-local-$$"
mv -Tf "$root/.current-local-$$" "$root/current"
echo "Selected directory patch: $release"
