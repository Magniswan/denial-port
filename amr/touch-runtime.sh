#!/bin/sh

setup_touch() {
    touch_owned=0
    touch_metadata=
    touch_path=${DENIAL_TOUCH_DEVICE:-$(sed -n 's/^[[:space:]]*"tp"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$firmware_profile" 2>/dev/null || :)}
    export LIBINPUT_QUIRKS_DIR=$system/usr/share/libinput
    touch_backup=
    if [ ! -e "$touch_path" ] && [ -n "${pen_touchName:-}" ] && [ -z "${DENIAL_TOUCH_DEVICE:-}" ]; then
        touch_path=
        for dev in /sys/class/input/event*; do
            [ "$(cat "$dev/device/name" 2>/dev/null)" = "$pen_touchName" ] || continue
            [ -z "$touch_path" ] || return 0
            touch_path=/dev/input/${dev##*/}
        done
    fi
    [ -n "$touch_path" ] || return 0
    touch_device=$(readlink -f "$touch_path") || return 0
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
    if [ ! -e "$touch_metadata" ]; then
        touch_tmp=$touch_metadata.denial.$$
        printf 'E:ID_INPUT=1\nE:ID_INPUT_TOUCHSCREEN=1\nE:ID_SEAT=seat0\nG:seat\nQ:seat\n' >"$touch_tmp"
        if [ -n "${DENIAL_TOUCH_CALIBRATION:-}" ]; then
            printf 'E:LIBINPUT_CALIBRATION_MATRIX=%s\n' "$DENIAL_TOUCH_CALIBRATION" >>"$touch_tmp"
        fi
        chmod 644 "$touch_tmp"
        mv "$touch_tmp" "$touch_metadata"
        touch_owned=1
    elif [ -n "${pen_touchName:-}" ] && [ -n "${DENIAL_TOUCH_CALIBRATION:-}" ] &&
         [ "$(cat "/sys/class/input/$touch_event/device/name")" = "$pen_touchName" ] &&
         ! grep -q '^E:LIBINPUT_CALIBRATION_MATRIX=' "$touch_metadata"; then
        cp -p "$touch_metadata" "$touch_metadata.denial.$$"
        touch_backup=$touch_metadata.denial.$$
        printf 'E:LIBINPUT_CALIBRATION_MATRIX=%s\n' "$DENIAL_TOUCH_CALIBRATION" >>"$touch_metadata"
    fi
    echo "DENIAL_TOUCH_READY device=$touch_device owned=$touch_owned"
}

cleanup_touch() {
    if [ -n "${touch_backup:-}" ] && [ -f "$touch_backup" ]; then
        mv -f "$touch_backup" "$touch_metadata"
        touch_backup=
    fi
    if [ "$touch_owned" = 1 ]; then
        rm -f -- "$touch_metadata"
        touch_owned=0
    fi
}
