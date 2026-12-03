#!/bin/sh

start_audio() {
    audio_pid=
    audio_worker=
    command -v pactl >/dev/null || return 0
    if pactl info >/dev/null 2>&1; then
        echo 'DENIAL_AUDIO using existing PulseAudio'
        return 0
    fi
    command -v pulseaudio >/dev/null || return 0

    audio_dir=$(mktemp -d "$XDG_RUNTIME_DIR/audio.XXXXXX")
    export PULSE_SERVER=unix:$audio_dir/native
    export PULSE_COOKIE=$audio_dir/cookie
    printf 'load-module module-native-protocol-unix socket=%s/native auth-cookie=%s/cookie\n' \
        "$audio_dir" "$audio_dir" >"$audio_dir/server.pa"
    pulseaudio -nF "$audio_dir/server.pa" --daemonize=no --exit-idle-time=-1 \
        --use-pid-file=no --log-target=stderr &
    audio_pid=$!
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        [ -S "$audio_dir/native" ] && break
        sleep 0.1
    done
    if ! pactl info >/dev/null 2>&1; then
        echo 'DENIAL_AUDIO private PulseAudio could not start'
        stop_audio
        unset PULSE_SERVER PULSE_COOKIE
        return 0
    fi

    speaker_pcm=${DENIAL_ALSA_PLAYBACK_PCM:-}
    if [ -z "$speaker_pcm" ]; then
        # Buildroot may set PCM default to PulseAudio. Use the firmware's
        # named speaker route when present, else resolve an ALSA playback card.
        if [ -r /etc/asound.conf ] && grep -Eq '^[[:space:]]*pcm\.speaker[[:space:]]*\{' /etc/asound.conf; then
            speaker_pcm=speaker
        elif [ -r /proc/asound/pcm ]; then
            speaker_pcm=$(awk -F '[-:]' '/playback [1-9]/ {printf "plughw:%d,%d\n", $1, $2; exit}' /proc/asound/pcm)
        fi
    fi
    if [ -n "$speaker_pcm" ]; then
        if pactl load-module module-alsa-sink "device=$speaker_pcm" sink_name=denial_speaker tsched=0 >/dev/null 2>&1; then
            pactl load-module module-suspend-on-idle >/dev/null 2>&1 || :
            echo "DENIAL_AUDIO ALSA speaker pcm=$speaker_pcm"
        elif command -v aplay >/dev/null && pactl load-module module-pipe-sink \
            "file=$audio_dir/speaker.pcm" sink_name=denial_speaker rate=48000 format=s16le channels=2 \
            'sink_properties=device.description=Speaker' >/dev/null; then
            (speaker_worker "$speaker_pcm") &
            audio_worker=$!
            echo "DENIAL_AUDIO speaker bridge pcm=$speaker_pcm"
        fi
        pactl set-default-sink denial_speaker >/dev/null 2>&1 || :
    fi
    if [ -S /run/dbus/system_bus_socket ] && pactl load-module module-bluetooth-discover >/dev/null 2>&1; then
        echo 'DENIAL_AUDIO listening for BlueZ audio devices'
    fi
}

speaker_worker() {
    player=
    idle=0
    trap 'if [ -n "$player" ]; then kill "$player" 2>/dev/null || :; wait "$player" || :; fi; exit 0' TERM INT
    while kill -0 "$audio_pid" 2>/dev/null; do
        if pactl list short sinks | awk '$2 == "denial_speaker" && $NF == "RUNNING" { found=1 } END { exit !found }'; then
            idle=0
            if [ -z "$player" ] || ! kill -0 "$player" 2>/dev/null; then
                if [ -n "$player" ]; then wait "$player" || :; fi
                aplay -q -D "$1" -t raw -c 2 -r 48000 -f S16_LE "$audio_dir/speaker.pcm" &
                player=$!
            fi
        elif [ -n "$player" ]; then
            idle=$((idle + 1))
            if [ "$idle" -ge 5 ]; then
                kill "$player" 2>/dev/null || :
                wait "$player" || :
                player=
            fi
        fi
        sleep 0.2
    done
}

stop_audio() {
    for pid in "${audio_worker:-}" "${audio_pid:-}"; do
        [ -n "$pid" ] || continue
        kill "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || :
    done
    if [ -n "${audio_dir:-}" ]; then
        rm -rf -- "$audio_dir"
    fi
}
