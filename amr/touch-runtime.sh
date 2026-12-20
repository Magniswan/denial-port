#!/bin/sh

setup_touch() {
    touch_owned=0
    touch_metadata=
    touch_path=${DENIAL_TOUCH_DEVICE:-$(sed -n 's/^[[:space:]]*"tp"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$firmware_profile" 2>/dev/null || :)}
    export LIBINPUT_QUIRKS_DIR=$system/usr/share/libinput
    touch_device=
    if [ -n "$touch_path" ] && [ -e "$touch_path" ]; then
        touch_device=$(readlink -f "$touch_path") || touch_device=
    fi
    if [ -z "$touch_device" ]; then
        # 固件 tp 路径是整机通用的，部分机型（如 melon）的总线名不同，
        # 按设备名回退查找触屏节点。
        for sysdev in /sys/class/input/event*; do
            [ -e "$sysdev/device/name" ] || continue
            case "$(cat "$sysdev/device/name" 2>/dev/null)" in
                *_ts|*touch*|*Touch*|*TP*) ;;
                *) continue ;;
            esac
            touch_device=/dev/input/${sysdev##*/}
            echo "DENIAL_TOUCH fallback device=$touch_device" >&2
            break
        done
    fi
    [ -n "$touch_device" ] || return 0
    touch_event=${touch_device##*/}
    touch_sysfs=/sys/class/input/$touch_event/uevent
    if [ ! -c "$touch_device" ] || [ ! -r "$touch_sysfs" ]; then
        echo "DENIAL_TOUCH unavailable device=$touch_path"
        return 0
    fi
    touch_major=$(sed -n 's/^MAJOR=//p' "$touch_sysfs")
    touch_minor=$(sed -n 's/^MINOR=//p' "$touch_sysfs")
    if [ -z "$touch_major" ] || [ -z "$touch_minor" ]; then
        return 0
    fi
    touch_metadata=/run/udev/data/c$touch_major:$touch_minor
    mkdir -p /run/udev/data
    if [ -e "$touch_metadata" ] && [ -n "${DENIAL_TOUCH_CALIBRATION:-}" ] &&
        ! grep -q '^E:LIBINPUT_CALIBRATION_MATRIX=' "$touch_metadata" 2>/dev/null; then
        # 固件已经生成了 udev 数据，不能覆盖；备份后追加标定，退出时还原。
        touch_backup=$touch_metadata.denial-backup
        if cp -a "$touch_metadata" "$touch_backup"; then
            printf 'E:LIBINPUT_CALIBRATION_MATRIX=%s\n' "$DENIAL_TOUCH_CALIBRATION" >>"$touch_metadata"
            echo "DENIAL_TOUCH calibration appended to firmware udev data" >&2
        else
            touch_backup=
        fi
    fi
    if [ ! -e "$touch_metadata" ]; then
        touch_tmp=$touch_metadata.denial.$$
        printf 'E:ID_INPUT=1\nE:ID_INPUT_TOUCHSCREEN=1\nE:ID_SEAT=seat0\nG:seat\nQ:seat\n' >"$touch_tmp"
        if [ -n "${DENIAL_TOUCH_CALIBRATION:-}" ]; then
            printf 'E:LIBINPUT_CALIBRATION_MATRIX=%s\n' "$DENIAL_TOUCH_CALIBRATION" >>"$touch_tmp"
        fi
        chmod 644 "$touch_tmp"
        mv "$touch_tmp" "$touch_metadata"
        touch_owned=1
    fi
    echo "DENIAL_TOUCH_READY device=$touch_device owned=$touch_owned"
}

cleanup_touch() {
    if [ "$touch_owned" = 1 ]; then
        rm -f -- "$touch_metadata"
        touch_owned=0
    fi
    if [ -n "${touch_backup:-}" ] && [ -e "$touch_backup" ]; then
        mv -f -- "$touch_backup" "$touch_metadata" 2>/dev/null || :
        touch_backup=
    fi
}
