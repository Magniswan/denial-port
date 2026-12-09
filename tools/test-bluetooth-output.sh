#!/bin/bash
# Exercise the production subscriber with a fake PulseAudio server and no audio device.
set -eu
source "$(dirname "$0")/../amr/audio-runtime.sh"
XDG_RUNTIME_DIR=$(mktemp -d)
server=$XDG_RUNTIME_DIR/server
mkdir "$server"
trap 'stop_audio; rm -rf "$XDG_RUNTIME_DIR"' EXIT
mkfifo "$server/events"
exec 6<>"$server/events"
pactl() {
    case "$1 $2" in
        'subscribe ') exec cat <&6 ;;
        'list short')
            case "$3" in
                modules) cat "$server/modules" ;;
                sinks) cat "$server/sinks" ;;
                sink-inputs) printf '7 1 app\n8 42 other\n' ;;
            esac ;;
        'load-module module-bluetooth-discover')
            echo '2 module-bluetooth-discover' >>"$server/modules"
            echo '3 bluez_sink.headset' >>"$server/sinks"
            echo 2 ;;
        'info ') printf 'Server Name: pulseaudio\nDefault Sink: %s\n' "$(cat "$server/default")" ;;
        'set-default-sink '*) echo "$2" >"$server/default"; echo "$*" >>"$server/calls" ;;
        'move-sink-input '*) echo "$*" >>"$server/calls" ;;
        *) return 1 ;;
    esac
}
set +u  # The POSIX runtime allows calls with omitted arguments.
echo speaker >"$server/default"
echo '1 speaker' >"$server/sinks"
: >"$server/modules"
wait_for_headset() {
    for ((i=0; i<100; i++)); do
        [[ $(cat "$server/default") != bluez_sink.headset ]] || return 0
        sleep .05
    done
    return 1
}
start_audio
wait_for_headset
echo speaker >"$server/default"
echo "Event 'change' on sink #1" >&6
sleep .2
test "$(cat "$server/default")" = speaker
printf '1 speaker\n4 bluez_sink.headset\n' >"$server/sinks"
echo "Event 'new' on sink #4" >&6
wait_for_headset
sleep .1
test "$(grep -c '^move-sink-input 7 bluez_sink.headset$' "$server/calls")" = 2
if grep -q '^move-sink-input 8' "$server/calls"; then exit 1; fi
test "$(wc -l <"$server/modules")" = 1
enable_bluetooth_discovery
test "$(wc -l <"$server/modules")" = 1
echo 'Bluetooth discovery on an existing server, manual override and reconnect passed'
stop_audio
audio_dir=

(
    audio_dir=$(mktemp -d "$XDG_RUNTIME_DIR/bluealsa.XXXXXX")
    bluealsa-aplay() { cat "$server/bluetooth"; }
    cat >"$server/bluetooth" <<'DEVICES'
**** List of PLAYBACK Bluetooth Devices ****
hci0: 02:00:00:00:01:01 [Demo Headset], trusted audio-card
  SCO (mSBC): S16_LE 1 channel 16000 Hz
  A2DP (SBC): S16_LE 2 channels 48000 Hz
**** List of CAPTURE Bluetooth Devices ****
hci0: 02:00:00:00:01:02 [Capture only], audio-card
  A2DP (SBC): S16_LE 2 channels 48000 Hz
DEVICES
    : >"$server/modules"
    pactl() {
        case "$1 $2" in
            'load-module module-alsa-sink')
                echo "5 ${*:2}" >>"$server/modules"
                echo 5 ;;
            'list short') cat "$server/modules" ;;
            'unload-module 5') : >"$server/modules" ;;
            *) return 1 ;;
        esac
    }
    sinks='1 speaker'
    sync_bluealsa_outputs
    test "$(wc -l <"$server/modules")" = 1
    grep -Fq "device.description='Demo Headset'" "$server/modules"
    sinks='2 bluez_sink.denial_02_00_00_00_01_01'
    sync_bluealsa_outputs
    test "$(wc -l <"$server/modules")" = 1
    sinks="$sinks
3 bluez_sink.02_00_00_00_01_01.a2dp_sink"
    sync_bluealsa_outputs
    test ! -s "$server/modules"
    sinks='1 speaker'
    sync_bluealsa_outputs
    test -s "$server/modules"
    : >"$server/bluetooth"
    sync_bluealsa_outputs
    test ! -s "$server/modules"
)
echo 'Preconnected BlueALSA playback, native takeover and disconnect passed'

# The headset's PCM can become available without any PulseAudio event.
(
    mkfifo "$server/pcm-events"
    exec 8<>"$server/pcm-events"
    dbus-monitor() { exec cat <&8; }
    bluealsa-aplay() { cat "$server/bluetooth"; }
    : >"$server/bluetooth"
    printf '2 module-bluetooth-discover\n' >"$server/modules"
    printf '1 speaker\n' >"$server/sinks"
    echo speaker >"$server/default"
    eval "$(declare -f pactl | sed '1s/pactl/mock_pactl/')"
    pactl() {
        if [[ $1 == load-module && $2 == module-alsa-sink ]]; then
            printf '3 bluez_sink.denial_02_00_00_00_01_01\n' >>"$server/sinks"
            echo 3
        else
            mock_pactl "$@"
        fi
    }
    trap stop_audio EXIT
    start_audio
    sleep .2
    printf 'hci0: 02:00:00:00:01:01 [Demo Headset], audio-card\n  A2DP (SBC): S16_LE 2 channels 48000 Hz\n' >"$server/bluetooth"
    printf 'sig\t0\t0\t:1.0\t(null)\t/org/bluealsa\torg.bluealsa.Manager1\tPCMAdded\n' >&8
    for ((i=0; i<40; i++)); do
        [[ $(cat "$server/default") != bluez_sink.denial_02_00_00_00_01_01 ]] || exit 0
        sleep .05
    done
    exit 1
)
echo 'Delayed BlueALSA PCM appeared without a PulseAudio event'
