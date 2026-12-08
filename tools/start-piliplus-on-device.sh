#!/bin/sh
# Launch the requested app in the active session for functional startup checks.
set -eu
state=${1:-/userdisk/denial}
pid=
for process in /proc/[0-9]*; do
    [ -r "$process/environ" ] || continue
    case "$(readlink "$process/exe" 2>/dev/null || :)" in
        */ld-linux-aarch64.so.1)
            if tr '\000' '\n' <"$process/cmdline" | grep -q "^$state/releases/.*/deniald$"; then
                pid=${process##*/}
                break
            fi
            ;;
    esac
done
[ -n "$pid" ] || { echo 'No active Denial session' >&2; exit 69; }
while IFS= read -r -d '' entry; do
    case "$entry" in
        HOME=*|XDG_*=*|WAYLAND_DISPLAY=*|DBUS_SESSION_BUS_ADDRESS=*|DENIAL_PORT_*=*|DENIAL_SETTINGS_*=*|PULSE_*=*|LANG=*|LC_*=*)
            export "$entry" ;;
    esac
done <"/proc/$pid/environ"
count=0
for socket in "$XDG_RUNTIME_DIR"/wayland-*; do
    [ -S "$socket" ] || continue
    WAYLAND_DISPLAY=${socket##*/}
    count=$((count + 1))
done
[ "$count" = 1 ] || { echo 'Ambiguous Wayland socket' >&2; exit 69; }
export WAYLAND_DISPLAY
if [ "${2:-}" = trace ]; then
    timeout -k 2 25 /bin/sh -x "$XDG_RUNTIME_DIR/denial-bin/piliplus" >"$state/run/piliplus-trace.log" 2>&1
    exit $?
fi
nohup setsid "$XDG_RUNTIME_DIR/denial-bin/piliplus" >"$state/run/piliplus.log" 2>&1 </dev/null &
echo "$!" >"$state/run/piliplus.pid"
# Let nohup establish its signal handling before the ADB login shell exits.
sleep 1
echo "PiliPlus pid=$! log=$state/run/piliplus.log"
