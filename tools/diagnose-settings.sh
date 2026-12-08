#!/bin/sh
# Run only in an explicitly started Denial session. This collects renderer
# diagnostics without screenshots or visual inspection.
set -eu
state=${1:-/userdisk/denial}
pid=
for process in /proc/[0-9]*; do
    [ -r "$process/environ" ] || continue
    case "$(readlink "$process/exe" 2>/dev/null || :)" in
        */ld-linux-aarch64.so.1)
            if tr '\000' '\n' <"$process/cmdline" | grep -Fxq "$state/current/deniald"; then
                pid=${process##*/}
                break
            fi
            # Immutable release path rather than the current symlink.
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
        HOME=*|XDG_*=*|WAYLAND_DISPLAY=*|DBUS_SESSION_BUS_ADDRESS=*|DENIAL_PORT_*=*|DENIAL_SETTINGS_*=*)
            export "$entry" ;;
    esac
done <"/proc/$pid/environ"
# The compositor chooses its socket after exec; /proc/environ only contains
# the original environment storage. Resolve the session's actual socket.
if [ -z "${WAYLAND_DISPLAY:-}" ]; then
    count=0
    for socket in "$XDG_RUNTIME_DIR"/wayland-*; do
        [ -S "$socket" ] || continue
        WAYLAND_DISPLAY=${socket##*/}
        count=$((count + 1))
    done
    [ "$count" = 1 ] || { echo 'Ambiguous Wayland socket' >&2; exit 69; }
    export WAYLAND_DISPLAY
fi
if [ -n "${DENIAL_DIAGNOSTIC_GPU_DIR:-}" ]; then
    export DENIAL_SETTINGS_GPU_DIR=$DENIAL_DIAGNOSTIC_GPU_DIR
fi
timeout -k 2 20 "$DENIAL_SETTINGS_BINARY" >"$state/run/settings-diagnostic.log" 2>&1 || result=$?
printf 'settings.exit=%s\n' "${result:-0}"
cat "$state/run/settings-renderer" "$state/run/settings-egl-check.log"
test ! -f "$state/run/settings-app-gpu.log" || tail -n 80 "$state/run/settings-app-gpu.log"
