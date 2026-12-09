#!/bin/sh

# BlueZ controls the adapter. On the Orange BES firmware, its UART must be
# awake before BlueZ can power the controller up. Keep the board-specific
# transport handling here, while other adapters use their normal BlueZ path.
prepare_bluetooth() {
    bt_switch=
    [ -c /dev/bes2600 ] || return 0
    grep -aq 'rockchip,rk3562-orange' /proc/device-tree/compatible || return 0
    command -v dbus-send >/dev/null || return 0
    for adapter in /sys/class/bluetooth/hci[0-9]*; do
        [ -d "$adapter" ] || continue
        bt_object=/org/bluez/${adapter##*/}
        break
    done
    [ -n "${bt_object:-}" ] || return 0
    bt_power=$(dbus-send --system --reply-timeout=1500 --print-reply --dest=org.bluez "$bt_object" \
        org.freedesktop.DBus.Properties.Get string:org.bluez.Adapter1 string:Powered 2>/dev/null |
        awk '/boolean/ {print $NF; exit}' || :)
    [ "$bt_power" = false ] || return 0
    for rfkill in /sys/class/rfkill/rfkill*; do
        [ -r "$rfkill/name" ] && [ "$(cat "$rfkill/name")" = bt_default ] || continue
        [ -r "$rfkill/type" ] && [ "$(cat "$rfkill/type")" = bluetooth ] || continue
        [ -w "$rfkill/soft" ] && [ "$(cat "$rfkill/hard")" = 0 ] || continue
        bt_previous_block=$(cat "$rfkill/soft")
        bt_switch=$rfkill/soft
        if printf '0\n' >"$bt_switch" && printf 'ifname:none cmd:BT_WAKEUP\n' >/dev/bes2600; then
            echo 'DENIAL_BLUETOOTH BES transport ready for BlueZ'
        else
            restore_bluetooth
        fi
        return 0
    done
}

restore_bluetooth() {
    [ -n "${bt_switch:-}" ] || return 0
    dbus-send --system --reply-timeout=1500 --print-reply --dest=org.bluez "$bt_object" \
        org.freedesktop.DBus.Properties.Set string:org.bluez.Adapter1 string:Powered variant:boolean:false \
        >/dev/null 2>&1 || :
    printf 'ifname:none cmd:BT_SLEEP\n' >/dev/bes2600 || :
    printf '%s\n' "$bt_previous_block" >"$bt_switch" || :
    bt_switch=
}
