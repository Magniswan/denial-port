#!/bin/sh

start_pipewire() {
    pipewire_root=$assets/bluetooth-audio
    pipewire_dir=$(mktemp -d "$XDG_RUNTIME_DIR/pipewire.XXXXXX") || return 1
    export PULSE_SERVER=unix:$pipewire_dir/pulse/native
    export PULSE_COOKIE=$pipewire_dir/cookie
    dd if=/dev/urandom of="$PULSE_COOKIE" bs=256 count=1 2>/dev/null || return 1
    speaker_pcm=$(speaker_playback_pcm)
    if [ -n "$speaker_pcm" ]; then
        # Insert into the existing array so this also works on PipeWire 0.3.
        awk -v dir="$pipewire_dir" '
            /^context.modules = \[/ { modules = 1 }
            modules && /^\]/ {
                printf "  { name = libpipewire-module-pipe-tunnel args = { tunnel.mode = sink pipe.filename = \"%s/speaker.pcm\" audio.format = S16LE audio.rate = 48000 audio.channels = 2 stream.props = { node.name = denial_speaker node.description = Speaker } } }\n", dir
                modules = 0
            }
            { print }
        ' "$pipewire_root/share/pipewire/pipewire.conf" >"$pipewire_dir/pipewire.conf" || return 1
    else
        cp "$pipewire_root/share/pipewire/pipewire.conf" "$pipewire_dir/pipewire.conf" || return 1
    fi
    pipewire_command pipewire -c "$pipewire_dir/pipewire.conf" >"$pipewire_dir/core.log" 2>&1 &
    pipewire_pid=$!
    attempt=0
    while [ ! -S "$pipewire_dir/pipewire-0" ]; do
        if ! kill -0 "$pipewire_pid" 2>/dev/null || [ "$attempt" -ge 30 ]; then
            tail -n 12 "$pipewire_dir/core.log" >&2
            return 1
        fi
        sleep 0.1
        attempt=$((attempt + 1))
    done
    pipewire_command pipewire -c pipewire-pulse.conf >"$pipewire_dir/pulse.log" 2>&1 &
    pipewire_pulse_pid=$!
    pipewire_command wireplumber >"$pipewire_dir/wireplumber.log" 2>&1 &
    wireplumber_pid=$!
    attempt=0
    while [ "$attempt" -lt 30 ]; do
        for service in "$pipewire_pid" "$pipewire_pulse_pid" "$wireplumber_pid"; do
            if ! kill -0 "$service" 2>/dev/null; then
                status=0
                wait "$service" || status=$?
                echo "DENIAL_AUDIO PipeWire process $service exited status=$status (core=$pipewire_pid pulse=$pipewire_pulse_pid policy=$wireplumber_pid)" >&2
                break 2
            fi
        done
        if [ -S "$pipewire_dir/pulse/native" ] &&
            LC_ALL=C pactl info | grep -q 'Server Name: PulseAudio (on PipeWire' &&
            pipewire_command wpctl status >/dev/null 2>&1; then
            start_pipewire_speaker || break
            audio_dir=$pipewire_dir
            watch_bluetooth_outputs &
            audio_route_worker=$!
            pipewire_command mpris-proxy &
            mpris_proxy_pid=$!
            echo 'DENIAL_AUDIO PipeWire Bluetooth active'
            return 0
        fi
        sleep 0.2
        attempt=$((attempt + 1))
    done
    for logfile in "$pipewire_dir/core.log" "$pipewire_dir/pulse.log" "$pipewire_dir/wireplumber.log"; do
        [ ! -f "$logfile" ] || tail -n 12 "$logfile" >&2
    done
    return 1
}

pipewire_command() (
    # Orange/FreeBuds can reconnect at 44.1 kHz with audible static. Restrict
    # AAC endpoint capabilities as well as local selection; 0 opts out.
    if [ -z "${DENIAL_BLUETOOTH_AAC_RATE+x}" ] &&
        grep -q 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible; then
        DENIAL_BLUETOOTH_AAC_RATE=48000
    fi
    export DENIAL_BLUETOOTH_AAC_RATE
    export XDG_RUNTIME_DIR=$pipewire_dir PIPEWIRE_RUNTIME_DIR=$pipewire_dir
    export PIPEWIRE_CONFIG_DIR=$pipewire_root/share/pipewire
    export PIPEWIRE_MODULE_DIR=$pipewire_root/lib/pipewire-0.3
    export SPA_PLUGIN_DIR=$pipewire_root/lib/spa-0.2
    export SPA_DATA_DIR=$pipewire_root/share/spa-0.2
    export WIREPLUMBER_CONFIG_DIR=$pipewire_root/share/wireplumber
    export WIREPLUMBER_DATA_DIR=$pipewire_root/share/wireplumber
    export WIREPLUMBER_MODULE_DIR=$pipewire_root/lib/wireplumber-0.4
    export XDG_CONFIG_HOME=$pipewire_dir/config
    export XDG_STATE_HOME=${XDG_STATE_HOME:-$pipewire_dir/state}
    export XDG_DATA_DIRS=$pipewire_root/share
    program=$1
    shift
    exec /lib/ld-linux-aarch64.so.1 --library-path "$pipewire_root/lib" "$pipewire_root/bin/$program" "$@"
)

start_pipewire_speaker() {
    [ -n "$speaker_pcm" ] || return 0
    # Use the firmware's ALSA plugin and mixer through its own aplay binary.
    audio_dir=$pipewire_dir
    attempt=0
    until pactl set-default-sink denial_speaker >/dev/null 2>&1; do
        [ "$attempt" -lt 30 ] || return 1
        sleep 0.1
        attempt=$((attempt + 1))
    done
    (audio_pid=$pipewire_pulse_pid; speaker_worker "$speaker_pcm") &
    audio_worker=$!
}

stop_pipewire() {
    for pid in "${mpris_proxy_pid:-}" "${wireplumber_pid:-}" "${pipewire_pulse_pid:-}" "${pipewire_pid:-}"; do
        [ -n "$pid" ] || continue
        kill "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || :
    done
    if [ -n "${pipewire_dir:-}" ]; then rm -rf -- "$pipewire_dir"; fi
}
