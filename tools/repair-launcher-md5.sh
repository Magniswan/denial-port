#!/bin/sh
# Update only the known launcher's changed asset certificate, preserving MD5 checks.
set -eu
patch=$1
base=${DENIAL_FALCON_PACKAGE_ROOT:-/userdisk/secondary/miniapp/data/mini_app/pkg/8001779591038452}
backup=${DENIAL_REPAIR_BACKUP_ROOT:-/userdisk/denial/backups/launcher-md5-20261205}
old_manifest= new_manifest= installer_md5=
while IFS='=' read -r key value; do
    case "$key" in
        original_manifest_md5) old_manifest=$value ;;
        repaired_manifest_md5) new_manifest=$value ;;
        installer_md5) installer_md5=$value ;;
    esac
done <"$patch/launcher-checks.conf"
test "${#old_manifest}" = 32 && test "${#new_manifest}" = 32 && test "${#installer_md5}" = 32
test "$(md5sum "$patch/install-denial.sh" | cut -d ' ' -f 1)" = "$installer_md5"
test "$(md5sum "$patch/manifest.json" | cut -d ' ' -f 1)" = "$new_manifest"
patched=0
for name in a b; do
    slot=$base/$name
    [ -f "$slot/manifest.json" ] || continue
    actual=$(md5sum "$slot/manifest.json" | cut -d ' ' -f 1)
    case "$actual" in
        "$old_manifest"|"$new_manifest") ;;
        *) echo "Unrecognized launcher manifest in slot $name; left unchanged" >&2; continue ;;
    esac
    mkdir -p "$backup/$name"
    [ -e "$backup/$name/manifest.json" ] || cp -p "$slot/manifest.json" "$backup/$name/manifest.json"
    [ -e "$backup/$name/install-denial.sh" ] || cp -p "$slot/assets/install-denial.sh" "$backup/$name/install-denial.sh"
    cp "$patch/install-denial.sh" "$slot/assets/install-denial.sh.next"
    chmod 700 "$slot/assets/install-denial.sh.next"
    mv -f "$slot/assets/install-denial.sh.next" "$slot/assets/install-denial.sh"
    cp "$patch/manifest.json" "$slot/manifest.json.next"
    mv -f "$slot/manifest.json.next" "$slot/manifest.json"
    test "$(md5sum "$slot/assets/install-denial.sh" | cut -d ' ' -f 1)" = "$installer_md5"
    test "$(md5sum "$slot/manifest.json" | cut -d ' ' -f 1)" = "$new_manifest"
    patched=$((patched + 1))
    echo "Launcher slot $name asset MD5 and size certificate updated"
done
[ "$patched" -gt 0 ] || { echo 'No matching 0.1.20 launcher found' >&2; exit 94; }
