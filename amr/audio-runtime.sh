#!/bin/sh

start_audio() {
    audio_pid=
    audio_worker=
    audio_route_worker=
    audio_dir=
    command -v pactl >/dev/null || return 0
    if pactl info >/dev/null 2>&1; then
        echo 'DENIAL_AUDIO using existing PulseAudio'
        audio_dir=$(mktemp -d "$XDG_RUNTIME_DIR/audio-route.XXXXXX")
        watch_bluetooth_outputs &
        audio_route_worker=$!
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

    speaker_pcm=$(speaker_playback_pcm)
    if [ -n "$speaker_pcm" ]; then
        # Preserve the native miniapp speaker level, including mute.
        if pactl load-module module-alsa-sink "device=$speaker_pcm" sink_name=denial_speaker tsched=0 >/dev/null 2>&1; then
            pactl load-module module-suspend-on-idle >/dev/null 2>&1 || :
            echo "DENIAL_AUDIO ALSA speaker pcm=$speaker_pcm"
        elif command -v aplay >/dev/null && pactl load-module module-pipe-sink \
            "file=$audio_dir/speaker.pcm" sink_name=denial_speaker rate=48000 format=s16le channels=2 \
            use_system_clock_for_timing=yes \
            'sink_properties=device.description=Speaker' >/dev/null; then
            (speaker_worker "$speaker_pcm") &
            audio_worker=$!
            echo "DENIAL_AUDIO speaker bridge pcm=$speaker_pcm"
        fi
        pactl set-default-sink denial_speaker >/dev/null 2>&1 || :
    fi
    watch_bluetooth_outputs &
    audio_route_worker=$!
}

speaker_playback_pcm() {
    if [ -n "${DENIAL_ALSA_PLAYBACK_PCM:-}" ]; then
        printf '%s\n' "$DENIAL_ALSA_PLAYBACK_PCM"
    elif [ -r /etc/asound.conf ] && grep -Eq '^[[:space:]]*pcm\.speaker[[:space:]]*\{' /etc/asound.conf; then
        echo speaker
    elif [ -r /proc/asound/pcm ]; then
        awk -F '[-:]' '/playback [1-9]/ {printf "plughw:%d,%d\n", $1, $2; exit}' /proc/asound/pcm
    fi
}

enable_bluetooth_discovery() {
    # PipeWire's session manager owns its Bluetooth devices.
    case "$(LC_ALL=C pactl info)" in *PipeWire*) return 0 ;; esac
    modules=$(pactl list short modules) || return 1
    if printf '%s\n' "$modules" | awk '$2 ~ /^module-(bluetooth|bluez5)-discover$/ {found=1} END {exit !found}'; then
        return 0
    fi
    if pactl load-module module-bluetooth-discover >/dev/null ||
       pactl load-module module-bluez5-discover >/dev/null; then
        echo 'DENIAL_AUDIO listening for BlueZ audio devices'
        return 0
    fi
    return 1
}

# A headset connected by the firmware before login can keep its A2DP
# transport in BlueALSA even after PulseAudio registers its own endpoints.
sync_bluealsa_outputs() (
    listing=$(bluealsa-aplay -l 2>/dev/null) || return 0
    devices=$(printf '%s\n' "$listing" | awk '
        /^\*\*\*\* List of CAPTURE/ {exit}
        /^hci[0-9]+:/ {
            addr=$2
            label=$0
            sub(/^[^[]*\[/, "", label)
            sub(/\],.*/, "", label)
        }
        /^[[:space:]]+A2DP \(/ && length(addr)==17 && addr ~ /^([[:xdigit:]][[:xdigit:]]:)+[[:xdigit:]][[:xdigit:]]$/ {
            print addr, label
        }')
    listed_ids=$(printf '%s\n' "$sinks" | awk -F '[[:space:].]+' '
        $2=="bluez_sink" || $2=="bluez_output" {print $3}')
    for record in "$audio_dir"/bt-*; do
        [ -f "$record" ] || continue
        addr=${record##*/bt-}
        id=$(printf '%s' "$addr" | tr : _)
        if printf '%s\n' "$devices" | grep -q "^$addr " &&
           ! printf '%s\n' "$listed_ids" | grep -Fxq "$id" &&
           printf '%s\n' "$listed_ids" | grep -Fxq "denial_$id"; then continue; fi
        unload_bluealsa_output "$record"
    done
    printf '%s\n' "$devices" | while read -r addr label; do
        [ -n "$addr" ] || continue
        [ ! -f "$audio_dir/bt-$addr" ] || continue
        id=$(printf '%s' "$addr" | tr : _)
        if printf '%s\n' "$listed_ids" | grep -Fxq -e "$id" -e "denial_$id"; then continue; fi
        # Keep the Bluetooth alias inside the nested PulseAudio property string.
        label=$(printf '%s' "$label" | tr -d "\042\047\134[:cntrl:]")
        module=$(pactl load-module module-alsa-sink "device=bluealsa:DEV=$addr,PROFILE=a2dp" \
            "sink_name=bluez_sink.denial_$id" tsched=0 mmap=0 channels=2 \
            "sink_properties=\"device.description='${label:-Bluetooth $addr}'\"") || continue
        echo "$module" >"$audio_dir/bt-$addr"
        echo "DENIAL_AUDIO BlueALSA output $addr $label"
    done
)

unload_bluealsa_output() {
    # An interrupted or restarted server can reassign module IDs.
    local record=$1 module id
    module=$(cat "$record")
    id=$(printf '%s' "${record##*/bt-}" | tr : _)
    if pactl list short modules | awk -v num="$module" -v name="sink_name=bluez_sink.denial_$id" '
        $1==num && $2=="module-alsa-sink" {for (i=3;i<=NF;i++) if ($i==name) owned=1}
        END {exit !owned}'; then
        pactl unload-module "$module" || return 0
    fi
    rm -f "$record"
}

# BlueZ Connected only confirms the device link. HFP or AVRCP can connect while
# A2DP is still missing, leaving the UI with no headphone output. Recover that
# partial connection without dropping a working transport or changing routing.
sync_pipewire_bluetooth_outputs() (
    command -v bluetoothctl >/dev/null && command -v dbus-send >/dev/null || return 0
    # No PipeWire card exists yet when only AVRCP/HFP has connected. Enumerate
    # BlueZ devices rather than relying on the audio object that is missing.
    devices=$(bluetoothctl devices 2>/dev/null) || return 0
    ids=$(printf '%s\n' "$devices" | awk '$1 == "Device" {gsub(/:/, "_", $2); print $2}')
    a2dp_outputs=$(pactl list sinks | awk '
        /^[[:space:]]*Name:/ {name=$2}
        /api.bluez5.profile = "a2dp-sink"/ {print name}') || return 0
    for record in "$audio_dir"/a2dp-*; do
        [ -f "$record" ] || continue
        printf '%s\n' "$ids" | grep -Fxq "${record##*/a2dp-}" || rm -f "$record"
    done
    for id in $ids; do
        address=$(printf '%s' "$id" | tr _ :)
        case "$address" in *[!0-9A-Fa-f:]*|'') continue ;; esac
        [ "${#address}" = 17 ] || continue
        record=$audio_dir/a2dp-$id
        if printf '%s\n' "$a2dp_outputs" | grep -Eq "^bluez_(sink|output)\.$id[.]"; then
            rm -f "$record"
            continue
        fi
        info=$(bluetoothctl info "$address" 2>/dev/null) || continue
        if ! printf '%s\n' "$info" | grep -q 'Connected: yes'; then
            rm -f "$record"
            continue
        fi
        printf '%s\n' "$info" | grep -q '0000110b-0000-1000-8000-00805f9b34fb' || continue
        # HFP is intentional while a microphone stream is open. Otherwise an
        # HFP-only fallback must not count as a recovered music/headphone sink.
        captures=$(pactl list short source-outputs) || continue
        [ -z "$captures" ] || continue
        attempts=0
        last=0
        now=$(date +%s)
        if [ -f "$record" ]; then
            read -r attempts last <"$record" || continue
        else
            # A codec switch temporarily removes its sink. Give normal BlueZ
            # negotiation time to finish before attempting partial recovery.
            printf '0 %s\n' "$now" >"$record"
            continue
        fi
        [ "$attempts" -lt 3 ] && [ "$((now - last))" -ge 5 ] || continue
        printf '%s %s\n' "$((attempts + 1))" "$now" >"$record"
        echo "DENIAL_AUDIO recovering missing A2DP output attempt=$((attempts + 1))"
        dbus-send --system --reply-timeout=4000 --print-reply --dest=org.bluez \
            "/org/bluez/hci0/dev_$id" org.bluez.Device1.ConnectProfile \
            string:0000110b-0000-1000-8000-00805f9b34fb >/dev/null 2>&1 || :
        captures=$(pactl list short source-outputs) || continue
        [ -z "$captures" ] || continue
        # A partial disconnect can leave the card on mSBC/CVSD even after the
        # media transport reconnects. Restore its highest-priority A2DP codec.
        profile=$(pactl list cards | awk -v card="bluez_card.$id" '
            /^[[:space:]]*Name:/ {selected=($2==card)}
            selected && $1 ~ /^a2dp-sink[^:]*:/ && /priority:/ && !/available: no/ {
                name=$1; sub(/:$/, "", name)
                priority=$0; sub(/.*priority: /, "", priority); sub(/,.*/, "", priority)
                if (priority+0 > best) {best=priority+0; target=name}
            }
            selected && /Active Profile:/ {active=$3}
            END {if (active ~ /^headset-/) print target}') || profile=
        if [ -n "$profile" ]; then
            pactl set-card-profile "bluez_card.$id" "$profile" >/dev/null 2>&1 || :
        fi
    done
)

# Track sink IDs as well as names so a reconnect selects the headset again.
# Changing the default by hand is respected until another headset appears.
watch_bluetooth_outputs() {
    export LC_ALL=C
    events=$audio_dir/route-events
    mkfifo "$events" || exit 1
    subscriber=
    pcm_monitor=
    trap 'exit 0' TERM INT
    trap 'for pid in "$subscriber" "$pcm_monitor"; do
        [ -z "$pid" ] || kill "$pid" 2>/dev/null || :
    done; rm -f "$events"' EXIT
    previous=
    bluealsa=0
    pipewire=0
    if pactl info | grep -q PipeWire; then
        pipewire=1
    elif command -v bluealsa-aplay >/dev/null; then
        bluealsa=1
    fi
    while :; do
        # Keep subscriber failure detectable while also accepting BlueALSA D-Bus events.
        exec 7<>"$events"
        pactl subscribe 7>&- >"$events" 2>/dev/null &
        subscriber=$!
        if [ "$bluealsa" = 1 ] && command -v dbus-monitor >/dev/null; then
            dbus-monitor --system --profile \
                "type='signal',sender='org.bluealsa',interface='org.bluealsa.Manager1'" \
                "type='signal',sender='org.bluealsa',interface='org.freedesktop.DBus.ObjectManager'" \
                7>&- >"$events" 2>/dev/null &
            pcm_monitor=$!
        fi
        # The firmware server can already be running with only its speaker.
        # Register discovery on the same server from which the UI lists sinks.
        enable_bluetooth_discovery || echo 'DENIAL_AUDIO Bluetooth discovery unavailable'
        while :; do
            if sinks=$(pactl list short sinks); then
                if [ "$bluealsa" = 1 ]; then
                    sync_bluealsa_outputs
                    sinks=$(pactl list short sinks) || sinks=
                elif [ "$pipewire" = 1 ]; then
                    sync_pipewire_bluetooth_outputs
                    sinks=$(pactl list short sinks) || sinks=
                fi
                outputs=$(printf '%s\n' "$sinks" | awk '$2 ~ /^bluez_(sink|output)\./ { print $1, $2 }')
                target=$(printf '%s\n' "$outputs" | awk -v old="$previous" 'NF == 2 && !index("\n" old "\n", "\n" $0 "\n") {sink=$2} END {print sink}')
                if [ -n "$target" ]; then
                    old=$(pactl info | sed -n 's/^Default Sink: //p')
                    old_id=$(printf '%s\n' "$sinks" | awk -v name="$old" '$2 == name { print $1 }')
                    if pactl set-default-sink "$target"; then
                        pactl list short sink-inputs | awk -v id="$old_id" '$2 == id {print $1}' |
                            while read -r stream; do pactl move-sink-input "$stream" "$target" 2>/dev/null || :; done
                        previous=$outputs
                    fi
                else
                    previous=$outputs
                fi
            fi
            # UI queries generate client events continuously. A per-read
            # timeout would restart for each unrelated event and could starve
            # the partial-A2DP retry forever. Bound the complete event wait.
            event_deadline=$(($(date +%s) + 5))
            while :; do
                event_wait=$((event_deadline - $(date +%s)))
                [ "$event_wait" -gt 0 ] || break
                [ "$event_wait" -le 5 ] || event_wait=5
                IFS= read -r -t "$event_wait" event <&7 || break
                case "$event" in
                    *" on sink #"*|*" on card #"*|*PCMAdded|*PCMRemoved|*InterfacesAdded|*InterfacesRemoved) break ;;
                esac
            done
            kill -0 "$subscriber" 2>/dev/null || break
        done
        exec 7<&-
        if [ -n "$pcm_monitor" ]; then
            kill "$pcm_monitor" 2>/dev/null || :
            wait "$pcm_monitor" || :
            pcm_monitor=
        fi
        wait "$subscriber" || :
        subscriber=
        sleep 2
    done
}

stop_speaker_reader() {
    [ -n "$player" ] || return 0
    kill "$player" 2>/dev/null || :
    # aplay can stay blocked reading the idle FIFO after SIGTERM.
    sleep 0.1
    kill -KILL "$player" 2>/dev/null || :
    wait "$player" 2>/dev/null || :
    player=
}

speaker_worker() {
    player=
    events=$audio_dir/speaker-events
    mkfifo "$events" || return 1
    LC_ALL=C pactl subscribe >"$events" &
    subscriber=$!
    trap 'exit 0' TERM INT
    trap 'stop_speaker_reader; kill "$subscriber" 2>/dev/null || :; wait "$subscriber" 2>/dev/null || :; rm -f "$events"' EXIT
    exec 8<"$events"
    while kill -0 "$audio_pid" 2>/dev/null; do
        if pactl list short sinks | awk -v sink="${speaker_sink:-denial_speaker}" '$2 == sink && $NF == "RUNNING" { found=1 } END { exit !found }'; then
            if [ -z "$player" ] || ! kill -0 "$player" 2>/dev/null; then
                if [ -n "$player" ]; then wait "$player" || :; fi
                aplay -q -D "$1" -t raw -c 2 -r 48000 -f S16_LE "$audio_dir/speaker.pcm" 8<&- &
                player=$!
            fi
        else
            stop_speaker_reader
        fi
        # Wake immediately on stream changes. The timeout also recovers a
        # reader that exits while the stream remains active.
        if kill -0 "$subscriber" 2>/dev/null; then
            while IFS= read -r -t 5 event <&8; do
                case "$event" in *" on sink #"*|*" on sink-input #"*) break ;; esac
            done
        else
            sleep 1
        fi
    done
}

stop_audio() {
    for pid in "${audio_route_worker:-}" "${audio_worker:-}" "${audio_pid:-}"; do
        [ -n "$pid" ] || continue
        kill "$pid" 2>/dev/null || :
        wait "$pid" 2>/dev/null || :
    done
    if [ -n "${audio_dir:-}" ]; then
        if [ -z "${audio_pid:-}" ]; then
            for record in "$audio_dir"/bt-*; do
                [ ! -f "$record" ] || unload_bluealsa_output "$record"
            done
        fi
        if [ "$audio_dir" != "${pipewire_dir:-}" ]; then rm -rf -- "$audio_dir"; fi
    fi
}
