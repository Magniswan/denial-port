#!/bin/sh
# Shared native miniapp speaker volume. Reads never change an output level.
set -eu
sysconfig=${DENIAL_SYS_CONFIG_BIN:-/usr/bin/sys_config}
audio=${DENIAL_HAL_AUDIO_BIN:-/usr/bin/hal-audio}
firmware=${DENIAL_VOLUME_FIRMWARE:-/usr/lib/libydhal_devices.so}
mixer=${DENIAL_AMIXER_BIN:-/usr/bin/amixer}
curve=$(dirname "$0")/pen-speaker-volume.tsv
last=${XDG_STATE_HOME:-/userdisk/denial/.local/state}/denial/last-speaker-volume
pending=${last%/*}/pending-speaker-volume
lockfile=${last%/*}/speaker-volume.lock
# 桌面会话的播放走 PipeWire，这一步只要十几毫秒，先做让音量条立刻出现。
sync_pulse() {
    for socket in /userdisk/denial/run/pipewire.*/pulse/native; do
        [ -S "$socket" ] || continue
        sink=$(PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl list short sinks 2>/dev/null |
            awk 'NR == 1 { print $2 }')
        [ -n "$sink" ] || sink=@DEFAULT_SINK@
        PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl set-sink-volume "$sink" "$1%" >/dev/null 2>&1 ||
            continue
        return 0
    done
    return 1
}

# 固件音量在这块固件上要经过 hal-audio，实测约 2 秒。放到后台串行处理，
# 连续按键只保留最新值，避免按键响应被拖慢。
queue_firmware() {
    [ -d "${pending%/*}" ] || mkdir -p "${pending%/*}"
    printf '%s\n' "$1" >"$pending.next" && mv -f "$pending.next" "$pending" || return 1
    [ -e "$lockfile" ] || : >"$lockfile"
    exec 9>"$lockfile"
    flock -n 9 2>/dev/null || return 0   # 已有 worker，新值已写入 pending
    (
        flock 9
        while :; do
            read -r value <"$pending" || break
            case "$value" in ''|*[!0-9]*) break ;; esac
            timeout -k 1 5 "$audio" --volume_set="$value" >/dev/null 2>&1 || :
            timeout -k 1 2 "$sysconfig" spk_volume "$value" >/dev/null 2>&1 || :
            [ "$(cat "$pending")" = "$value" ] && break
        done
    ) &
    return 0
}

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
    sync_pulse "$value" || :
    # Orange 那台固件有已验证的音量曲线，直接写 mixer；其余固件走后台 HAL。
    signature=$(sha256sum "$firmware" 2>/dev/null || :)
    if [ "${signature%% *}" = 4e7474b427426702ce93fa5bac1e231264a0bac9a05bc7494c206a78d8d192c4 ] &&
       [ -r "$curve" ] && [ -x "$mixer" ]; then
        raw=$(awk -v level="$value" '$1 == level { print $2 }' "$curve")
        case "$raw" in ''|*[!0-9]*) exit 65 ;; esac
        [ "$raw" -le 255 ] || exit 65
        timeout -k 1 2 "$mixer" -c 0 cset numid=49 "$raw,$raw" >/dev/null
        timeout -k 1 2 "$sysconfig" spk_volume "$value" >/dev/null
    else
        queue_firmware "$value"
    fi
    if [ "$value" -gt 0 ]; then
        mkdir -p "${last%/*}"
        printf '%s\n' "$value" >"$last.next"
        mv "$last.next" "$last"
    fi
    read_level
}
# 读桌面会话当前音量（PipeWire sink），触屏/设置里调过之后按键要用它做基准
read_desktop_level() {
    for socket in /userdisk/denial/run/pipewire.*/pulse/native; do
        [ -S "$socket" ] || continue
        level=$(PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl list sinks 2>/dev/null |
            sed -n 's/.*Volume:[^%]*\([0-9][0-9]*\)%.*/\1/p' | head -1)
        case "$level" in ''|*[!0-9]*) continue ;; esac
        [ "$level" -le 100 ] || continue
        printf '%s\n' "$level"
        return 0
    done
    return 1
}

case "${1:-}" in
    get) read_level ;;
    get-desktop) read_desktop_level ;;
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
