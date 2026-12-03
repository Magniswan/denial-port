#!/bin/sh
# Fixed-action adapter for the profiled Orange firmware, used only by Denial.
set -eu
[ "$(uname -m)" = aarch64 ] && [ "$(uname -r)" = 5.10.160 ] &&
    grep -q 'rockchip,rk3562-orange' /proc/device-tree/compatible && [ "$(id -u)" = 0 ] || exit 92

available=yes
if [ -r /data/cfg/ota_shm_data ]; then
    ota=$(hexdump -s 9 -n 1 -e '1/1 "%d"' /data/cfg/ota_shm_data)
    [ "$ota" = 0 ] || available=no
fi
[ -x /usr/bin/safe_powerdown ] && [ -x /sbin/reboot ] || available=no
case "${1:-}" in
    status)
        printf '{"Reboot":"%s","PowerOff":"%s","Suspend":"na","Hibernate":"na"}\n' "$available" "$available"
        ;;
    Reboot|PowerOff)
        [ "$available" = yes ] || { echo 'System power is unavailable during firmware update' >&2; exit 75; }
        # Serialize across repeated requests. Give the menu time to consume the
        # acknowledgement; the worker must survive compositor/session exit.
        mkdir /tmp/denial-system-power.lock 2>/dev/null || exit 75
        trap 'rmdir /tmp/denial-system-power.lock 2>/dev/null || :' EXIT
        export DENIAL_PEN_REQUESTED_ACTION=$1
        nohup /bin/sh -c '
            sleep 1
            sync
            case "$DENIAL_PEN_REQUESTED_ACTION" in
                Reboot) /sbin/reboot ;;
                PowerOff) /usr/bin/safe_powerdown nodelay ;;
            esac
            rmdir /tmp/denial-system-power.lock 2>/dev/null || :
        ' </dev/null >/tmp/denial-system-power.log 2>&1 &
        trap - EXIT
        ;;
    *) echo 'Unsupported system action' >&2; exit 64 ;;
esac
