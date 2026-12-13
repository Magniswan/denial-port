#!/bin/sh
# Session adapter for the firmware-owned supplicant. Never starts a second
# supplicant/DHCP owner, and never puts a password on a command line or disk.
set -eu
umask 077
action=${1:-status}
shift
control=${DENIAL_WPA_CONTROL_DIR:-/run/wpa_supplicant}
iface=${DENIAL_WIFI_INTERFACE:-wlan0}
case "$iface" in ''|*[!a-zA-Z0-9_.-]*) exit 64 ;; esac
client() { timeout -k 1 4 wpa_cli -p "$control" -i "$iface" "$@"; }
ok() { [ "$(client "$@")" = OK ]; }
radio() {
    if [ -c /dev/bes2600 ] && command -v hal-wifi >/dev/null 2>&1 &&
        ( . "$(dirname "$0")/device-profile.sh" && pen_matches && [ "$pen_wifi" = bes2600 ] ); then
        timeout -k 1 5 hal-wifi "$1" >/dev/null 2>&1
    elif [ "$1" = open ]; then ip link set "$iface" up
    else ip link set "$iface" down; fi
}
network_id() { case "$1" in ''|*[!0-9]*) exit 64 ;; esac; }
case "$action" in
    status)
        [ "$(client ping)" = PONG ] || exit 69
        printf 'interface=%s\n' "$iface"
        client status
        printf '__NETWORKS__\n'
        client scan_results
        printf '__SAVED__\n'
        client list_networks
        ;;
    enable) radio open ;;
    disable) radio close ;;
    scan) ok scan ;;
    disconnect) ok disconnect ;;
    forget) network_id "$1"; ok remove_network "$1"; ok save_config ;;
    connect-saved)
        network_id "$1"
        radio open
        ok select_network "$1"
        ;;
    connect)
        hex=$1 security=$2 ssid=$3
        case "$hex" in ''|*[!0-9a-fA-F]*) exit 64 ;; esac
        [ "${#hex}" -le 64 ] && [ $(( ${#hex} % 2 )) -eq 0 ] || exit 64
        case "$security" in open|wpaPersonal) ;; *) exit 65 ;; esac
        radio open
        psk=
        if [ "$security" = wpaPersonal ]; then
            IFS= read -r password
            case "$password" in
                *[!0-9a-fA-F]*) raw=0 ;; *) raw=1 ;;
            esac
            if [ "${#password}" -eq 64 ] && [ "$raw" = 1 ]; then psk=$password
            else
                lib=$DENIAL_PORT_RUNTIME/system/usr/lib/aarch64-linux-gnu
                desktop=$DENIAL_PORT_DESKTOP
                psk=$(printf '%s\n' "$password" | "$lib/ld-linux-aarch64.so.1" --inhibit-cache \
                    --library-path "$desktop/usr/lib/aarch64-linux-gnu:$desktop/lib/aarch64-linux-gnu:$lib:$DENIAL_PORT_RUNTIME/system/lib/aarch64-linux-gnu" \
                    "$desktop/usr/bin/wpa_passphrase" "$ssid" 2>/dev/null |
                    awk '$1 ~ /^psk=[[:xdigit:]]+$/ && length($1) == 68 { print substr($1, 5) }')
            fi
            unset password
            [ "${#psk}" -eq 64 ] || exit 65
        fi
        id=$(client add_network)
        network_id "$id"
        accepted=0
        cleanup() { [ "$accepted" = 1 ] || client remove_network "$id" >/dev/null 2>&1 || :; }
        trap cleanup EXIT
        ok set_network "$id" ssid "$hex"
        if [ "$security" = open ]; then ok set_network "$id" key_mgmt NONE
        else printf '%s\n' "$psk" | "$DENIAL_WIFI_SECRET_HELPER" "$control/$iface" "$id"; fi
        unset psk
        ok select_network "$id"
        accepted=1
        # Persist explicitly created profiles. Do not rewrite or replace the
        # firmware configuration; report failure rather than promising a save.
        ok save_config || { echo 'Wi-Fi connected profile is not persistent' >&2; exit 74; }
        ;;
    *) exit 64 ;;
esac
