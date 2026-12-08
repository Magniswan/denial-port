#!/bin/sh
# Orange Buildroot: retain the firmware bus and libraries, add only UPower.
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
package=$base/upower-0.99.20
binary=$package/usr/libexec/upowerd
state=${DENIAL_UPOWER_STATE:-$base/upower-state}
target=/etc/dbus-1/system.conf
config=$state/system.conf
mkdir -p "$state/history"

has_owner() {
    dbus-send --system --reply-timeout=1500 --print-reply \
        --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.NameHasOwner string:org.freedesktop.UPower |
        grep -q 'boolean true'
}

owned_pid() {
    [ -r "$state/pid" ] || return 1
    read -r service_pid <"$state/pid"
    case "$service_pid" in ''|*[!0-9]*) return 1 ;; esac
    [ -r "/proc/$service_pid/cmdline" ] || return 1
    tr '\000' '\n' <"/proc/$service_pid/cmdline" | grep -Fxq "$binary"
}

reload_bus() {
    dbus-send --system --reply-timeout=3000 --print-reply \
        --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.ReloadConfig >/dev/null
}

case "${1:-start}" in
    daemon)
        unset LD_PRELOAD LD_AUDIT LD_LIBRARY_PATH
        export UPOWER_CONF_FILE_NAME=$package/etc/UPower/UPower.conf
        export UPOWER_HISTORY_DIR=$state/history
        exec /lib/ld-linux-aarch64.so.1 \
            --preload "$package/libpen-upower-uevent.so" \
            --library-path "$package/usr/lib/aarch64-linux-gnu:/lib:/usr/lib" "$binary"
        ;;
    start)
        has_owner && { echo 'UPOWER already running'; exit 0; }
        test -x "$binary"
        grep -aq 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible
        if ! cmp -s "$config" "$target"; then
            # Do not replace another component's mount or change the EROFS image.
            if awk '$2 == "/etc/dbus-1/system.conf" {found=1} END {exit !found}' /proc/mounts; then
                echo 'UPower: system.conf is already mounted by another component' >&2
                exit 1
            fi
            cp "$target" "$state/firmware-system.conf"
            awk '
                {
                    sub(/<\/busconfig>/,
                        "<policy user=\"root\"><allow own=\"org.freedesktop.UPower\"/></policy>" \
                        "<policy context=\"default\"><allow send_destination=\"org.freedesktop.UPower\"/></policy></busconfig>")
                    print
                }
            ' "$state/firmware-system.conf" >"$config"
            chmod 644 "$config"
            mount --bind "$config" "$target"
        fi
        reload_bus
        # nohup must install its signal handling before the invoking ADB exits.
        nohup /bin/sh "$0" daemon </dev/null >"$state/daemon.log" 2>&1 &
        printf '%s\n' "$!" >"$state/pid"
        attempt=0
        while [ "$attempt" -lt 30 ]; do
            if has_owner; then echo 'UPOWER ready'; exit 0; fi
            sleep 0.1
            attempt=$((attempt + 1))
        done
        echo "UPower failed; see $state/daemon.log" >&2
        exit 1
        ;;
    stop|disable)
        if owned_pid; then
            kill "$service_pid"
            attempt=0
            while owned_pid && [ "$attempt" -lt 30 ]; do
                sleep 0.1
                attempt=$((attempt + 1))
            done
            if owned_pid; then echo 'UPower did not stop' >&2; exit 1; fi
        fi
        if [ "$1" = disable ] && cmp -s "$config" "$target"; then
            umount "$target"
            reload_bus
        fi
        ;;
    status)
        has_owner
        ;;
    *) echo 'usage: upower-service.sh start|stop|disable|status' >&2; exit 2 ;;
esac
