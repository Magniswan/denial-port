#!/bin/sh
# Run an audio diagnostic against the active session, never a stale socket.
set -eu
for entry in /proc/[0-9]*; do
    [ -r "$entry/environ" ] || continue
    tr '\000' '\n' <"$entry/cmdline" 2>/dev/null | grep -q '/deniald$' || continue
    while IFS= read -r -d '' variable; do
        case "$variable" in
            HOME=*|XDG_*=*|DBUS_SESSION_BUS_ADDRESS=*|PULSE_*=*|DENIAL_PORT_COMPOSITOR=*) export "$variable" ;;
        esac
    done <"$entry/environ"
    assets=${DENIAL_PORT_COMPOSITOR%/*}
    pipewire_root=$assets/bluetooth-audio
    pipewire_dir=${PULSE_SERVER#unix:}
    pipewire_dir=${pipewire_dir%/pulse/native}
    export PIPEWIRE_RUNTIME_DIR=$pipewire_dir
    . "$assets/pipewire-runtime.sh"
    case "${1:-}" in
        --tool)
            shift
            export PIPEWIRE_CONFIG_DIR=$pipewire_root/share/pipewire
            export PIPEWIRE_MODULE_DIR=$pipewire_root/lib/pipewire-0.3
            export SPA_PLUGIN_DIR=$pipewire_root/lib/spa-0.2
            /lib/ld-linux-aarch64.so.1 --library-path "$pipewire_root/lib:$assets/runtime/system/lib/aarch64-linux-gnu" "$@"
            ;;
        wpctl|pw-cli|pw-top|pw-dump) pipewire_command "$@" ;;
        *) "$@" ;;
    esac
    exit
done
echo 'No active Denial compositor' >&2
exit 69
