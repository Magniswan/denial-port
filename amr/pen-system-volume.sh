#!/bin/sh
# Shared native miniapp speaker volume. Reads never change an output level.
set -eu
sysconfig=${DENIAL_SYS_CONFIG_BIN:-/usr/bin/sys_config}
audio=${DENIAL_HAL_AUDIO_BIN:-/usr/bin/hal-audio}
firmware=${DENIAL_VOLUME_FIRMWARE:-/usr/lib/libydhal_devices.so}
mixer=${DENIAL_AMIXER_BIN:-/usr/bin/amixer}
curve=$(dirname "$0")/pen-speaker-volume.tsv
last=${XDG_STATE_HOME:-/userdisk/denial/.local/state}/denial/last-speaker-volume
read_level() {
    value=$(timeout -k 1 2 "$sysconfig" spk_volume)
    case "$value" in ''|*[!0-9]*) return 1 ;; esac
    [ "$value" -le 100 ] || return 1
    printf '%s\n' "$value"
}
write_level() {
    value=$1
    case "$value" in ''|*[!0-9]*) exit 64 ;; esac
    [ "$value" -le 100 ] || exit 64
    # This exact Orange firmware uses the table for speaker numid 49. Preserve
    # its curve without the hal-audio test tool's two-second shutdown delay.
    # Other firmware stays on its own HAL rather than reusing an unknown curve.
    signature=$(sha256sum "$firmware" 2>/dev/null || :)
    if [ "${signature%% *}" = 4e7474b427426702ce93fa5bac1e231264a0bac9a05bc7494c206a78d8d192c4 ] &&
       [ -r "$curve" ] && [ -x "$mixer" ]; then
        raw=$(awk -v level="$value" '$1 == level { print $2 }' "$curve")
        case "$raw" in ''|*[!0-9]*) exit 65 ;; esac
        [ "$raw" -le 255 ] || exit 65
        timeout -k 1 2 "$mixer" -c 0 cset numid=49 "$raw,$raw" >/dev/null
    else
        timeout -k 1 5 "$audio" --volume_set="$value" >/dev/null
    fi
    timeout -k 1 2 "$sysconfig" spk_volume "$value" >/dev/null
    # 桌面会话的播放走 PipeWire，固件音量不影响它；两边一起调才一致。
    for socket in /userdisk/denial/run/pipewire.*/pulse/native; do
        [ -S "$socket" ] || continue
        # 桌面会话可能没有默认 sink，按名字取第一个 sink 再设音量
        sink=$(PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl list short sinks 2>/dev/null |
            awk 'NR == 1 { print $2 }')
        [ -n "$sink" ] || sink=@DEFAULT_SINK@
        if PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl set-sink-volume "$sink" "$value%" >/dev/null 2>&1; then
            break
        fi
    done
    if [ "$value" -gt 0 ]; then
        mkdir -p "${last%/*}"
        printf '%s\n' "$value" >"$last.next"
        mv "$last.next" "$last"
    fi
    read_level
}
case "${1:-}" in
    get) read_level ;;
    set) [ "$#" = 2 ] || exit 64; write_level "$2" ;;
    toggle)
        current=$(read_level)
        if [ "$current" -gt 0 ]; then
            mkdir -p "${last%/*}"
            printf '%s\n' "$current" >"$last.next"
            mv "$last.next" "$last"
            write_level 0
        else
            value=5
            [ ! -f "$last" ] || read -r value <"$last"
            write_level "$value"
        fi ;;
    *) exit 64 ;;
esac
