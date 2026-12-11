#!/bin/sh
# Run through inspect-session-audio.sh in a disposable validation session.
set -eu
address=$1
rounds=${2:-12}
case "$address" in *[!0-9A-Fa-f:]*|'') exit 2 ;; esac
test "${#address}" = 17
id=$(printf '%s' "$address" | tr : _)
object=/org/bluez/hci0/dev_$id
base=${DENIAL_PORT_COMPOSITOR%/*}
report=/tmp/denial-bluetooth-stress.tsv
printf 'round\tmode\tconnected\toutput\tdefault\tcodec\tplayer\n' >"$report"
round=1
while [ "$round" -le "$rounds" ]; do
    mode=reconnect
    if [ "$((round % 3))" = 0 ]; then
        mode=partial
        dbus-send --system --reply-timeout=8000 --print-reply --dest=org.bluez "$object" \
            org.bluez.Device1.DisconnectProfile string:0000110b-0000-1000-8000-00805f9b34fb >/dev/null 2>&1 || :
    else
        dbus-send --system --reply-timeout=8000 --print-reply --dest=org.bluez "$object" \
            org.bluez.Device1.Disconnect >/dev/null 2>&1 || :
    fi
    sleep 1
    if [ "$mode" = reconnect ] || ! bluetoothctl info "$address" | grep -q 'Connected: yes'; then
        mode=reconnect
        dbus-send --system --reply-timeout=8000 --print-reply --dest=org.bluez "$object" \
            org.bluez.Device1.Connect >/dev/null 2>&1 || :
    fi
    attempt=0
    target=
    while [ "$attempt" -lt 80 ]; do
        target=$(pactl list sinks | awk -v id="$id" '
            /^[[:space:]]*Name:/ {name=$2}
            /api.bluez5.profile = "a2dp-sink"/ && name ~ ("^bluez_output\\." id "[.]") {print name; exit}')
        [ -z "$target" ] || break
        sleep 0.25
        attempt=$((attempt + 1))
    done
    connected=no
    bluetoothctl info "$address" | grep -q 'Connected: yes' && connected=yes
    selected=$(pactl info | sed -n 's/^Default Sink: //p')
    output=no
    default=no
    codec=none
    player=skipped
    if [ -n "$target" ]; then
        output=yes
        [ "$selected" != "$target" ] || default=yes
        # Keep the user's selected volume throughout reconnect validation.
        codec=$(pactl list sinks | sed -n 's/.*api.bluez5.codec = "\([^"]*\)"/\1/p' | head -n 1)
        # Same decoder, ring buffer, CPAL and ALSA plugin as YetEaseMusic.
        player=fail
        if env DENIAL_PORT_DESKTOP="$base/desktop-apps" \
            ALSA_PLUGIN_DIR="$base/desktop-apps/opt/yeteasemusic/alsa-lib" \
            LD_LIBRARY_PATH="$base/components/linux-arm64-libs/lib:$base/desktop-apps/usr/lib/aarch64-linux-gnu" \
            /tmp/denial-player-probe /tmp/denial-music35.wav 8 >"/tmp/denial-player-round-$round.log" 2>&1; then
            player=ok
        fi
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$round" "$mode" "$connected" "$output" "$default" "$codec" "$player" >>"$report"
    echo "Bluetooth round $round/$rounds connected=$connected output=$output default=$default codec=$codec player=$player"
    round=$((round + 1))
done
