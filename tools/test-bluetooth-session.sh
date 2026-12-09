#!/usr/bin/env bash
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
mkdir "$test_dir/hci0"
journal=$test_dir/bluetooth
power_file=$test_dir/powered
bluetoothctl() {
    case "$1" in
        devices) echo 'Device 02:00:00:00:01:01 Test headset' ;;
        info) echo 'Connected: yes' ;;
        connect) printf '%s\n' "$2" >>"$test_dir/connections" ;;
    esac
}
timeout() { shift; "$@"; }

# Replace hardware paths only. Exercise the production D-Bus and journal logic.
source <(sed -e "s|/sys/class/bluetooth|$test_dir|g" -e "s|/sys/class/rfkill|$test_dir|g" \
    -e 's|\[ -c /dev/bes2600 |[ -f /dev/bes2600 |' -e "s|/dev/bes2600|$test_dir/bes2600|g" \
    "$root/amr/bluetooth-runtime.sh")
dbus-send() {
    test "$5" = /org/bluez/hci0
    case "$6" in
        org.freedesktop.DBus.Properties.Get)
            printf '   variant       boolean %s\n' "$(cat "$power_file")"
            ;;
        org.freedesktop.DBus.Properties.Set)
            if [[ -f $test_dir/fail-set ]]; then
                return 1
            fi
            printf '%s\n' "${9##*:}" >"$power_file"
            ;;
    esac
}

# The journal must outlive the session that prepared the adapter.
echo true >"$power_file"
(prepare_bluetooth "$journal")
test "$(cat "$power_file")" = false
(activate_bluetooth "$journal")
test "$(cat "$power_file")" = true
test "$(cat "$test_dir/connections")" = 02:00:00:00:01:01
(restore_bluetooth "$journal")
test "$(cat "$power_file")" = true
test ! -e "$journal"
test ! -e "$journal.devices"

echo false >"$power_file"
prepare_bluetooth "$journal"
echo true >"$power_file" # user enables Bluetooth from Denial
restore_bluetooth "$journal"
test "$(cat "$power_file")" = false
test ! -e "$journal"

echo true >"$power_file"
touch "$test_dir/fail-set"
if prepare_bluetooth "$journal"; then
    echo 'Expected a failed power-off to abort desktop entry' >&2
    exit 1
fi
test -f "$journal"
restore_bluetooth "$journal"
test "$(cat "$power_file")" = true
test ! -e "$journal"

rm "$test_dir/fail-set"
prepare_bluetooth "$journal"
touch "$test_dir/fail-set"
if restore_bluetooth "$journal"; then
    echo 'Expected a failed restore to preserve the journal' >&2
    exit 1
fi
test -f "$journal"
rm "$test_dir/fail-set"
restore_bluetooth "$journal"
test "$(cat "$power_file")" = true
test ! -e "$journal"

mkdir "$test_dir/rfkill0"
echo bt_default >"$test_dir/rfkill0/name"
echo bluetooth >"$test_dir/rfkill0/type"
echo 0 >"$test_dir/rfkill0/hard"
touch "$test_dir/bes2600"
for blocked in 0 1; do
    echo "$blocked" >"$test_dir/rfkill0/soft"
    echo false >"$power_file"
    prepare_bluetooth "$journal"
    test "$(cat "$power_file")" = false
    test "$(cat "$test_dir/rfkill0/soft")" = 0
    test "$(cat "$test_dir/bes2600")" = 'ifname:none cmd:BT_WAKEUP'
    echo true >"$power_file"
    restore_bluetooth "$journal"
    test "$(cat "$power_file")" = false
    test "$(cat "$test_dir/rfkill0/soft")" = "$blocked"
    if [[ $blocked = 1 ]]; then
        test "$(cat "$test_dir/bes2600")" = 'ifname:none cmd:BT_SLEEP'
    else
        test "$(cat "$test_dir/bes2600")" = 'ifname:none cmd:BT_WAKEUP'
    fi
done

echo 'Bluetooth entry, exit and recovery tests passed'
