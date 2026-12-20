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
# 会话里可能有多个 sink（扬声器 + 蓝牙），要调正在播放的那个。
pulse_target() {
    for socket in /userdisk/denial/run/pipewire.*/pulse/native; do
        [ -S "$socket" ] || continue
        line=$(PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl list short sinks 2>/dev/null |
            awk '$5 == "RUNNING" { print; exit }')
        [ -n "$line" ] || line=$(PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl list short sinks 2>/dev/null | head -1)
        sink=$(printf '%s\n' "$line" | awk '{ print $2 }')
        [ -n "$sink" ] || continue
        printf '%s %s\n' "$socket" "$sink"
        return 0
    done
    return 1
}

# 桌面会话的播放走 PipeWire，这一步只要十几毫秒，先做让音量条立刻出现。
sync_pulse() {
    target=$(pulse_target) || return 1
    socket=${target%% *}
    sink=${target#* }
    PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl set-sink-volume "$sink" "$1%" >/dev/null 2>&1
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
    elif [ "${DENIAL_VOLUME_PULSE_ONLY:-}" = 1 ] ||
         { [ -z "${DENIAL_VOLUME_PULSE_ONLY:-}" ] &&
           [ -n "$(ls -d /userdisk/denial/run/pipewire.*/pulse/native 2>/dev/null | head -1)" ]; }; then
        # 会话里除了改桌面音量，也要同步硬件增益（hal-audio / spk_volume）；
        # 否则桌面到 100% 时硬件仍停在低档，声音很小。硬件写入走后台队列，
        # 按键步进只读桌面音量、不回读固件值，避免数值来回跳。
        queue_firmware "$value"
        printf '%s\n' "$value" >"$last.next" && mv -f "$last.next" "$last" || :
    else
        # 会话外（或没有 PipeWire）保持同步写入，返回值即最新固件音量。
        timeout -k 1 5 "$audio" --volume_set="$value" >/dev/null
        timeout -k 1 2 "$sysconfig" spk_volume "$value" >/dev/null
    fi
    if [ "$value" -gt 0 ]; then
        mkdir -p "${last%/*}"
        printf '%s\n' "$value" >"$last.next"
        mv "$last.next" "$last"
    fi
    read_level
}
# 读桌面会话当前音量（正在播放的 sink），触屏/设置里调过之后按键要用它做基准
read_desktop_level() {
    target=$(pulse_target) || return 1
    socket=${target%% *}
    sink=${target#* }
    level=$(PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl list sinks 2>/dev/null |
        awk -v sink="$sink" '$1 == "Name:" && $2 == sink { found = 1 }
            found && /Volume:/ { if (match($0, /[0-9]+%/)) { print substr($0, RSTART, RLENGTH - 1); exit } }')
    case "$level" in ''|*[!0-9]*) return 1 ;; esac
    [ "$level" -le 100 ] || return 1
    printf '%s\n' "$level"
}

# 设置 / 触屏改音量只动 PipeWire sink，这里轮询并把硬件增益同步成同一值，
# 让设备音量与桌面显示一致；桌面会话结束（socket 消失）时自动退出。
watch_desktop_level() {
    # 等 PipeWire 的 sink 就绪：刚启动时可能还没有 sink，此时初始化会落空，
    # 之后 sink 以默认值出现又会被当成用户音量写回固件。
    attempt=0
    while [ "$attempt" -lt 15 ]; do
        pulse_target >/dev/null 2>&1 && break
        attempt=$((attempt + 1))
        sleep 1
    done
    sleep 2
    # 进入桌面时先以设备（固件）音量为准初始化桌面音量：用户可能刚在原厂桌面
    # 把音量调到 0 或其它值，桌面不能沿用上一次的旧值。
    initial=$(read_level 2>/dev/null || :)
    if [ -n "$initial" ]; then
        sync_pulse "$initial" || :
        previous=$initial
        sleep 2
        sync_pulse "$initial" || :
    else
        previous=
    fi
    while :; do
        target=$(pulse_target) || exit 0
        socket=${target%% *}
        sink=${target#* }
        level=$(PULSE_SERVER="unix:$socket" timeout -k 1 2 pactl list sinks 2>/dev/null |
            awk -v sink="$sink" '$1 == "Name:" && $2 == sink { found = 1 }
                found && /Volume:/ { if (match($0, /[0-9]+%/)) { print substr($0, RSTART, RLENGTH - 1); exit } }')
        case "$level" in ''|*[!0-9]*) level= ;; esac
        if [ -n "$level" ] && [ "$level" != "$previous" ]; then
            previous=$level
            queue_firmware "$level"
            if [ "$level" -gt 0 ]; then
                mkdir -p "${last%/*}"
                printf '%s\n' "$level" >"$last.next" && mv -f "$last.next" "$last" || :
            fi
        fi
        sleep 1
    done
}

case "${1:-}" in
    get) read_level ;;
    get-desktop) read_desktop_level ;;
    watch) watch_desktop_level ;;
    sync-firmware)
        value=$(cat "$last" 2>/dev/null) || exit 0
        case "$value" in ''|*[!0-9]*) exit 0 ;; esac
        queue_firmware "$value" ;;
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
