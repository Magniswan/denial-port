#!/usr/bin/env bash
set -eo pipefail
source "$(dirname "$0")/../amr/audio-runtime.sh"
audio_dir=$(mktemp -d)
trap 'rm -rf "$audio_dir"' EXIT
id=02_00_00_00_01_01
devices='Device 02:00:00:00:01:01 Headset'
connected=yes
audio_sink=yes
now=100
sinks=
sink_details=
captures=
card_details=
pactl() {
    case "$*" in
        'list sinks') printf '%s\n' "$sink_details" ;;
        'list short source-outputs') printf '%s' "$captures" ;;
        'list cards') printf '%s\n' "$card_details" ;;
        'set-card-profile '*) echo "$*" >>"$audio_dir/profiles" ;;
        *) return 1 ;;
    esac
}
bluetoothctl() {
    if [ "$1" = devices ]; then printf '%s\n' "$devices"; return 0; fi
    printf 'Connected: %s\n' "$connected"
    if [ "$audio_sink" = yes ]; then echo 'UUID: Audio Sink (0000110b-0000-1000-8000-00805f9b34fb)'; fi
    return 0
}
date() { echo "$now"; }
dbus-send() { printf '%s\n' "$*" >>"$audio_dir/calls"; }
sync_pipewire_bluetooth_outputs
test ! -f "$audio_dir/calls"
now=106
sync_pipewire_bluetooth_outputs
test "$(wc -l <"$audio_dir/calls")" = 1
grep -q "dev_$id org.bluez.Device1.ConnectProfile" "$audio_dir/calls"
# Repeated server events cannot flood BlueZ or retry forever.
sync_pipewire_bluetooth_outputs
test "$(wc -l <"$audio_dir/calls")" = 1
for now in 112 118 124; do sync_pipewire_bluetooth_outputs; done
test "$(wc -l <"$audio_dir/calls")" = 3
# A working output, even if manually deselected, is never reconfigured.
sinks="14 bluez_output.$id.1 PipeWire s16le 2ch 48000Hz SUSPENDED"
sink_details="Name: bluez_output.$id.1
api.bluez5.profile = \"a2dp-sink\""
sync_pipewire_bluetooth_outputs
test ! -f "$audio_dir/a2dp-$id"
test "$(wc -l <"$audio_dir/calls")" = 3
sinks=
sink_details=
connected=no
sync_pipewire_bluetooth_outputs
connected=yes
audio_sink=no
sync_pipewire_bluetooth_outputs
test "$(wc -l <"$audio_dir/calls")" = 3
audio_sink=yes
sync_pipewire_bluetooth_outputs
now=130
sync_pipewire_bluetooth_outputs
test "$(wc -l <"$audio_dir/calls")" = 4
devices=
sync_pipewire_bluetooth_outputs
test ! -f "$audio_dir/a2dp-$id"
echo 'PipeWire partial connection recovery, retry bounds and manual routing passed'

# A handsfree output is not the missing high-fidelity headphone output.
devices='Device 02:00:00:00:01:01 Headset'
sink_details="Name: bluez_output.$id.0
api.bluez5.profile = \"headset-head-unit\""
card_details="Name: bluez_card.$id
 a2dp-sink-sbc: SBC (priority: 18, available: yes)
 a2dp-sink-aac: AAC (priority: 19, available: yes)
 a2dp-sink-ldac: LDAC (priority: 20, available: no)
 Active Profile: headset-head-unit-msbc"
captures='18 4 microphone'
sync_pipewire_bluetooth_outputs
test "$(wc -l <"$audio_dir/calls")" = 4
captures=
sync_pipewire_bluetooth_outputs
now=136
sync_pipewire_bluetooth_outputs
test "$(wc -l <"$audio_dir/calls")" = 5
grep -Fxq "set-card-profile bluez_card.$id a2dp-sink-aac" "$audio_dir/profiles"
rm -f "$audio_dir/a2dp-$id"
echo 'HFP-only recovery selects the best available A2DP codec and preserves microphone use'

# A temporary missing sink during a codec switch retains the selected codec.
card_details=${card_details/headset-head-unit-msbc/a2dp-sink-sbc}
rm -f "$audio_dir/profiles"
sync_pipewire_bluetooth_outputs
test ! -f "$audio_dir/profiles"
now=142
sync_pipewire_bluetooth_outputs
test ! -f "$audio_dir/profiles"
# A microphone may start while ConnectProfile is in flight.
card_details=${card_details/Active Profile: a2dp-sink-sbc/Active Profile: headset-head-unit-msbc}
dbus-send() { printf '%s\n' "$*" >>"$audio_dir/calls"; captures='18 4 microphone'; }
now=148
sync_pipewire_bluetooth_outputs
test ! -f "$audio_dir/profiles"
echo 'Codec transitions and microphones starting during recovery are preserved'

# A desktop polling its audio state floods the subscriber with client events.
# Those events must not postpone the periodic partial-connection repair.
(
    unset -f date
    mkfifo "$audio_dir/server-events"
    exec 9<>"$audio_dir/server-events"
    : >"$audio_dir/calls"
    echo no >"$audio_dir/connected"
    pactl() {
        case "$*" in
            info) echo 'Server Name: PulseAudio (on PipeWire 0.3.65)' ;;
            'list short sinks') : ;;
            'list sinks'|'list cards'|'list short source-outputs') : ;;
            subscribe) exec cat <&9 ;;
            *) return 1 ;;
        esac
    }
    bluetoothctl() {
        if [ "$1" = devices ]; then echo 'Device 02:00:00:00:01:01 Headset'; return; fi
        printf 'Connected: %s\n' "$(cat "$audio_dir/connected")"
        echo 'UUID: Audio Sink (0000110b-0000-1000-8000-00805f9b34fb)'
    }
    watch_bluetooth_outputs &
    watcher=$!
    flood=
    trap 'kill "$watcher" ${flood:-} 2>/dev/null || :; wait "$watcher" 2>/dev/null || :' EXIT
    sleep 0.2
    echo yes >"$audio_dir/connected"
    (for ((i=0; i<280; i++)); do echo "Event 'change' on client #4" >&9; sleep .05; done) &
    flood=$!
    for ((i=0; i<250; i++)); do
        [ ! -s "$audio_dir/calls" ] || break
        sleep .05
    done
    test -s "$audio_dir/calls"
    echo 'A2DP recovery remains bounded under continuous unrelated client events'
)
