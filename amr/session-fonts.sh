#!/bin/sh
# Flutter's Linux directory font manager scans /usr/share/fonts directly.
# The supervisor creates a private mount namespace before starting this session.
set -eu
fonts=$1
test -r "$fonts/NotoSansCJKsc-Regular.otf"
test ! -e /usr/share/fonts
test "$(readlink /proc/self/ns/mnt)" != "$(readlink /proc/1/ns/mnt)"
stage=$(mktemp -d /tmp/denial-share.XXXXXX)
trap 'umount -l "$stage" 2>/dev/null || :; rmdir "$stage"' EXIT
mount -t tmpfs -o mode=755,size=1m tmpfs "$stage"
mkdir "$stage/.denial-firmware"
mount --rbind /usr/share "$stage/.denial-firmware"
for entry in /usr/share/* /usr/share/.[!.]* /usr/share/..?*; do
    [ -e "$entry" ] || [ -L "$entry" ] || continue
    ln -s ".denial-firmware/${entry##*/}" "$stage/${entry##*/}"
done
ln -s "$fonts" "$stage/fonts"
mount --move "$stage" /usr/share
echo "DENIAL_FONTS /usr/share/fonts -> $fonts"
