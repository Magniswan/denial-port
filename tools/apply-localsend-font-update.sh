#!/bin/sh
# Apply a local directory patch to a matching online release. Retain the old
# tree and shared package cache. Every modified hard link is replaced by rename.
set -eu
set -o pipefail
root=/userdisk/denial
patch=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
(cd "$patch" && sha256sum -c SHA256SUMS)
exec 9>"$root/install.lock"
flock -n 9 || exit 75
base=$(readlink -f "$root/current")
case "$base" in "$root"/releases/*) ;; *) exit 93 ;; esac
id=$(sha256sum "$patch/SHA256SUMS" | cut -c1-16)
case "$base" in "$root"/releases/localsend-fonts-"$id".*) exit 0 ;; esac
test -f "$base/installation.sha256" && test ! -L "$base/desktop-apps"
(cd "$base" && sha256sum -c "$patch/base.sha256")
stage=$(mktemp -d "$root/releases/.localsend-fonts.XXXXXX")
trap 'rm -rf "$stage"' EXIT
cp -al "$base/." "$stage/"
cd "$stage"
app=desktop-apps/opt/localsend_app
for path in display-session run-denial.sh fonts.conf session-fonts.sh desktop-runtime.sh \
            "$app/lib/libwindow_manager_plugin.so" "$app/window-manager-LICENSE"; do
    cp "$patch/${path##*/}" "$path.next"
    case "$path" in display-session|*.sh) chmod 755 "$path.next" ;; esac
    mv -f "$path.next" "$path"
    sha256sum "$path" >>local-font-files.new
done
# Keep both the program inventory and the full installation inventory accurate.
awk '$2 !~ /^desktop-apps\//' local-font-files.new >program-font-files.new
for file in files.sha256 installation.sha256; do
    updates=local-font-files.new
    if [ "$file" = files.sha256 ]; then updates=program-font-files.new; fi
    awk 'NR==FNR {changed[$2]=1; next} !($2 in changed)' "$updates" "$file" >"$file.next"
    cat "$updates" >>"$file.next"
    mv -f "$file.next" "$file"
    if [ "$file" = files.sha256 ]; then sha256sum files.sha256 >>local-font-files.new; fi
done
sha256sum -c local-font-files.new
rm local-font-files.new program-font-files.new
printf '%s\n' "$base" >previous-release.next
mv -f previous-release.next previous-release
release=$root/releases/localsend-fonts-$id.${stage##*.}
mv "$stage" "$release"
ln -s "$release" "$root/.font-current-$$"
mv -Tf "$root/.font-current-$$" "$root/current"
echo "Selected $release"
