#!/bin/sh

bluetooth_power() {
    dbus-send --system --reply-timeout=1500 --print-reply --dest=org.bluez "$1" \
        org.freedesktop.DBus.Properties.Get string:org.bluez.Adapter1 string:Powered |
        awk '$1 == "variant" && $2 == "boolean" { print $3; exit }'
}

set_bluetooth_power() {
    dbus-send --system --reply-timeout=1500 --print-reply --dest=org.bluez "$1" \
        org.freedesktop.DBus.Properties.Set string:org.bluez.Adapter1 string:Powered "variant:boolean:$2" \
        >/dev/null
}

prepare_bluetooth() (
    journal=$1
    command -v dbus-send >/dev/null || return 0
    for adapter in /sys/class/bluetooth/hci[0-9]*; do
        [ -d "$adapter" ] || continue
        object=/org/bluez/${adapter##*/}
        break
    done
    [ -n "${object:-}" ] || return 0
    powered=$(bluetooth_power "$object") || return 1
    case "$powered" in true|false) ;; *) return 1 ;; esac

    switch=
    blocked=
    # Leave the BES UART awake so the desktop can power BlueZ on later.
    if [ "$powered" = false ] && [ -c /dev/bes2600 ]; then
        for rfkill in /sys/class/rfkill/rfkill*; do
            [ -r "$rfkill/name" ] && [ "$(cat "$rfkill/name")" = bt_default ] || continue
            [ -r "$rfkill/type" ] && [ "$(cat "$rfkill/type")" = bluetooth ] || continue
            [ -w "$rfkill/soft" ] && [ "$(cat "$rfkill/hard")" = 0 ] || continue
            blocked=$(cat "$rfkill/soft") || return 1
            case "$blocked" in 0|1) ;; *) return 1 ;; esac
            switch=$rfkill/soft
            break
        done
    fi

    # The supervisor's recovery process also handles killed session runners.
    printf '%s\n' "$object" "$powered" "$switch" "$blocked" >"$journal.tmp" &&
        mv -f "$journal.tmp" "$journal" || return 1

    # Save the active headsets before dropping their old BlueALSA transports.
    : >"$journal.devices"
    if [ "$powered" = true ] && command -v bluetoothctl >/dev/null; then
        bluetoothctl devices | awk '$1 == "Device" {print $2}' |
            while read -r address; do
                case "$address" in *[!0-9A-Fa-f:]*|'') continue ;; esac
                [ "${#address}" = 17 ] || continue
                if bluetoothctl info "$address" | grep -q 'Connected: yes'; then
                    printf '%s\n' "$address" >>"$journal.devices"
                fi
            done
    fi
    if [ "$powered" = true ]; then
        set_bluetooth_power "$object" false || return 1
    elif [ -n "$switch" ]; then
        printf '0\n' >"$switch" && printf 'ifname:none cmd:BT_WAKEUP\n' >/dev/bes2600 || return 1
    fi
    [ "$(bluetooth_power "$object")" = false ] || return 1
    echo 'DENIAL_BLUETOOTH radio off for desktop entry'
)

activate_bluetooth() (
    [ -f "$1" ] || return 0
    { IFS= read -r object && IFS= read -r powered; } <"$1" || return 1
    [ "$powered" = true ] || return 0
    set_bluetooth_power "$object" true || return 1
    [ -f "$1.devices" ] || return 0
    while read -r address; do
        case "$address" in *[!0-9A-Fa-f:]*|'') continue ;; esac
        [ "${#address}" = 17 ] || continue
        # The new audio server must own endpoints before reconnecting A2DP.
        timeout 12 bluetoothctl connect "$address" ||
            echo "DENIAL_BLUETOOTH reconnect pending $address" >&2
    done <"$1.devices"
)

restore_bluetooth() (
    [ -f "$1" ] || return 0
    { IFS= read -r object && IFS= read -r powered &&
        IFS= read -r switch && IFS= read -r blocked; } <"$1" || return 1

    if [ -f "$1.bluealsa" ]; then
        # PipeWire has exited. A pending BlueZ Connect can still hold the adapter
        # busy, including after the client that sent Connect has timed out.
        set_bluetooth_power "$object" false || return 1
        resume_stock_bluetooth_audio "$1.bluealsa" || return 1
    fi

    if [ "$blocked" = 1 ]; then
        # Restore the firmware's radio block even while BlueZ is still trying
        # to connect. The kernel block also cancels the in-flight connection.
        printf 'ifname:none cmd:BT_SLEEP\n' >/dev/bes2600 || :
        printf '%s\n' "$blocked" >"$switch" || return 1
    fi

    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        if [ "$(bluetooth_power "$object")" = "$powered" ]; then
            rm -f "$1" "$1.devices" || return 1
            echo "DENIAL_BLUETOOTH restored powered=$powered"
            return 0
        fi
        set_bluetooth_power "$object" "$powered" 2>/dev/null || :
        sleep 0.5
    done
    return 1
)

stock_bluealsa_owner() {
    dbus-send --system --reply-timeout=1500 --print-reply --dest=org.freedesktop.DBus \
        /org/freedesktop/DBus org.freedesktop.DBus.GetConnectionUnixProcessID string:org.bluealsa 2>/dev/null |
        awk '$1 == "uint32" { print $2; exit }'
}

suspend_stock_bluetooth_audio() (
    owner=$(stock_bluealsa_owner) || return 1
    [ -n "$owner" ] || return 0
    parent=$(awk '{ print $4 }' "/proc/$owner/stat") || return 1
    case "$(readlink "/proc/$owner/exe")" in
        /usr/bin/bluealsa) ;;
        /userdata/local/bluealsa_custom/bluealsa_orig)
            [ "${pen_customBluealsa:-0}" = 1 ] && pen_matches || return 1
            tr '\000' '\n' <"/proc/$parent/cmdline" | grep -Fxq /usr/bin/runBlueAlsa || return 1
            signature=$(sha256sum "/proc/$owner/exe") || return 1
            [ "${signature%% *}" = 82b984d4c9e593f834eef11bc29037aa1777aa4162c9f2be72ddbf6f1347994a ] || return 1 ;;
        *) echo 'DENIAL_AUDIO unknown BlueALSA owner' >&2; return 1 ;;
    esac
    guardian=$(awk '{ print $4 }' "/proc/$parent/stat") || return 1
    # guardian_run 在 melon 上是 busybox 脚本（exe 指向 /usr/bin/busybox），
    # 只看 exe 会误判成不认识的原厂布局而放过它，原厂 bluealsa 继续占着 A2DP
    # 端点，PipeWire 只剩 HFP（蓝牙耳机无声）。按 cmdline 判断。
    if ! tr '\000' '\n' <"/proc/$guardian/cmdline" | grep -Fxq /usr/bin/guardian_run ||
        ! tr '\000' '\n' <"/proc/$guardian/cmdline" | grep -Fxq /usr/bin/runBlueAlsa; then
        echo 'DENIAL_BLUETOOTH stock audio guardian mismatch; leaving it running' >&2
        return 0
    fi
    started=$(awk '{ print $22 }' "/proc/$guardian/stat") || return 1
    [ -n "$started" ] || return 1
    printf '%s %s\n' "$guardian" "$started" >"$1.tmp" && mv -f "$1.tmp" "$1" || return 1
    kill -STOP "$guardian" || return 1
    [ "$(stock_bluealsa_owner)" = "$owner" ] || return 1
    kill -TERM "$owner" || return 1
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        [ -n "$(stock_bluealsa_owner)" ] || return 0
        sleep 0.1
    done
    return 1
)

resume_stock_bluetooth_audio() (
    [ -f "$1" ] || return 0
    read -r guardian started <"$1" || return 1
    if [ "$(awk '{ print $22 }' "/proc/$guardian/stat" 2>/dev/null)" = "$started" ]; then
        kill -CONT "$guardian" || return 1
    fi
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        if [ -n "$(stock_bluealsa_owner)" ]; then
            rm -f "$1"
            return
        fi
        sleep 0.2
    done
    return 1
)

if [ "${DENIAL_BLUETOOTH_RECOVERY:-0}" = 1 ]; then
    restore_bluetooth "$1"
fi
