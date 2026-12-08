#!/bin/sh
# Install a verified directory update, without an AMR or firmware changes.
set -eu
umask 077
patch=$1
root=/userdisk/denial
services=$root/services
package=$services/upower-0.99.20
grep -aq 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible
(cd "$patch" && sha256sum -c SHA256SUMS)
release=$(readlink -f "$root/current")
case "$release" in "$root"/releases/*) ;; *) exit 93 ;; esac
mkdir -p "$services"
stage=$(mktemp -d "$services/.upower.XXXXXX")
tar -xf "$patch/upower-arm64.tar" -C "$stage"
test -s "$stage/usr/libexec/upowerd"
test -s "$stage/libpen-upower-uevent.so"
backup=$root/backups/upower-$(date +%Y%m%d-%H%M%S)-$$
mkdir -p "$backup"
cp -p "$release/run-denial.sh" "$backup/"
cp -p "$release/files.sha256" "$backup/"
if [ -f "$services/upower-service.sh" ]; then
    cp -p "$services/upower-service.sh" "$backup/"
    sh "$services/upower-service.sh" stop
fi
if [ -d "$package" ]; then mv "$package" "$backup/package"; fi
chown -R 0:0 "$stage"
find "$stage" -type d -exec chmod 755 {} \;
find "$stage" -type f -exec chmod 644 {} \;
chmod 755 "$stage/usr/bin/upower" "$stage/usr/libexec/upowerd" "$stage/upower-service.sh"
mv "$stage" "$package"
cp "$package/upower-service.sh" "$services/upower-service.sh.next"
chmod 700 "$services/upower-service.sh.next"
mv "$services/upower-service.sh.next" "$services/upower-service.sh"
cp "$patch/run-denial.sh" "$release/run-denial.sh.next"
chmod 700 "$release/run-denial.sh.next"
mv "$release/run-denial.sh.next" "$release/run-denial.sh"
(
    cd "$release"
    awk '$2 != "run-denial.sh"' files.sha256 >files.next
    sha256sum run-denial.sh >>files.next
    mv files.next files.sha256
    sha256sum -c files.sha256 >/dev/null
)
sh "$services/upower-service.sh" start
sync
echo "UPOWER_INSTALLED backup=$backup"
