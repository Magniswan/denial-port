#!/bin/sh
# Orange Buildroot: retain the firmware bus and libraries, add only UPower.
set -eu
umask 077
base=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
package=$base/upower-0.99.20
binary=$package/usr/libexec/upowerd
shim=$package/libpen-upower-uevent.so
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
    tr '\000' '\n' <"/proc/$service_pid/cmdline" | grep -Fxq "${1:-$binary}"
}

stop_owned() {
    owned_pid "$1" || return 0
    kill "$service_pid" || ! owned_pid "$1" || return 1
    attempt=0
    while owned_pid "$1" && [ "$attempt" -lt 30 ]; do
        sleep 0.1
        attempt=$((attempt + 1))
    done
    if owned_pid "$1"; then echo 'UPower did not stop' >&2; return 1; fi
}

reload_bus() {
    dbus-send --system --reply-timeout=3000 --print-reply \
        --dest=org.freedesktop.DBus /org/freedesktop/DBus \
        org.freedesktop.DBus.ReloadConfig >/dev/null
}

case "${1:-start}" in
    daemon)
        # A long-lived service must not retain Falcon's session launch lock.
        # Keep the lock in the foreground runner/supervisor, which owns it.
        for descriptor in /proc/$$/fd/*; do
            target=$(readlink "$descriptor" 2>/dev/null || :)
            # Leave the shell's script reader alone until exec. In particular,
            # inherited DRM descriptors also keep the dead miniapp's master.
            case "$target" in */launch.lock|/dev/dri/*|/dev/input/*) ;; *) continue ;; esac
            descriptor=${descriptor##*/}
            case "$descriptor" in ''|*[!0-9]*|0|1|2) continue ;; esac
            eval "exec $descriptor>&-"
        done
        unset LD_PRELOAD LD_AUDIT LD_LIBRARY_PATH
        export UPOWER_CONF_FILE_NAME=$package/etc/UPower/UPower.conf
        export UPOWER_HISTORY_DIR=$state/history
        exec /lib/ld-linux-aarch64.so.1 \
            --preload "$shim" \
            --library-path "$package/usr/lib/aarch64-linux-gnu:/lib:/usr/lib" "$binary"
        ;;
    start)
        test -x "$binary"
        test -s "$shim"
        . "$base/../device-profile.sh"
        pen_matches && [ "$pen_upower" = 1 ] || exit 92
        case "$base" in
            */releases/online-*/services)
                # Earlier online releases recorded only the PID. Match the
                # entire binary argument beneath this installation's releases.
                releases=${base%/online-*/services}
                if [ -r "$state/pid" ]; then
                    read -r previous_pid <"$state/pid"
                    case "$previous_pid" in
                        ''|*[!0-9]*) ;;
                        *)
                            if [ -r "/proc/$previous_pid/cmdline" ]; then
                                previous=$(tr '\000' '\n' <"/proc/$previous_pid/cmdline" |
                                    grep '/services/upower-0\.99\.20/usr/libexec/upowerd$' || :)
                                case "$previous" in
                                    "$releases"/online-*/services/upower-0.99.20/usr/libexec/upowerd)
                                        if [ "$previous" != "$binary" ]; then stop_owned "$previous"; fi
                                        ;;
                                esac
                            fi
                            ;;
                    esac
                fi
                ;;
        esac
        has_owner && { echo 'UPOWER already running'; exit 0; }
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
            if owned_pid "$binary" && grep -Fq "$shim" "/proc/$service_pid/maps" && has_owner; then
                echo 'UPOWER ready'; exit 0
            fi
            sleep 0.1
            attempt=$((attempt + 1))
        done
        stop_owned "$binary" || :
        echo "UPower failed; see $state/daemon.log" >&2
        exit 1
        ;;
    stop|disable)
        stop_owned "$binary"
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
