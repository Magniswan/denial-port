#!/bin/sh
set -eu
umask 077

desktop=$DENIAL_PORT_DESKTOP
system=$DENIAL_PORT_RUNTIME/system
lib=$system/usr/lib/aarch64-linux-gnu
loader=$lib/ld-linux-aarch64.so.1
libraries=$desktop/usr/lib/aarch64-linux-gnu:$desktop/lib/aarch64-linux-gnu:$lib:$system/lib/aarch64-linux-gnu
export GTK_THEME=Adwaita
export TMPDIR=$XDG_RUNTIME_DIR

packaged() {
    program=$1
    shift
    "$loader" --inhibit-cache --library-path "$libraries" "$desktop/usr/bin/$program" "$@"
}

dialog() {
    packaged yad --center --width=390 --height=180 "$@"
}

message() {
    dialog --title="$1" --text-info --wrap --button='关闭:0' || :
}

wifi_client() {
    if command -v wpa_cli >/dev/null 2>&1; then
        wpa_cli -p "$control" -i "$iface" "$@"
    else
        packaged wpa_cli -p "$control" -i "$iface" "$@"
    fi
}

find_wifi() {
    for control in "${DENIAL_WPA_CONTROL_DIR:-/run/wpa_supplicant}" /var/run/wpa_supplicant /tmp/wpa_supplicant; do
        for socket in "$control"/"${DENIAL_WIFI_INTERFACE:-}"*; do
            [ -S "$socket" ] || continue
            iface=${socket##*/}
            [ -z "${DENIAL_WIFI_INTERFACE:-}" ] || [ "$iface" = "$DENIAL_WIFI_INTERFACE" ] || continue
            if [ "$(wifi_client ping 2>/dev/null)" = PONG ]; then return 0; fi
        done
        [ -z "${DENIAL_WPA_CONTROL_DIR:-}" ] || break
    done
    return 1
}

enable_wifi() {
    if [ -c /dev/bes2600 ] && command -v hal-wifi >/dev/null 2>&1 &&
        grep -aq 'rockchip,rk3562-orange' /proc/device-tree/compatible; then
        # The firmware manager owns this radio and may undo a raw link change.
        timeout -k 1 5 hal-wifi open >/dev/null 2>&1 || return 1
    else
        ip link set "$iface" up || return 1
    fi
    for attempt in 1 2 3 4 5; do
        state=$(wifi_client status | sed -n 's/^wpa_state=//p')
        case "$state" in
            ''|INTERFACE_DISABLED) sleep 1 ;;
            *) return 0 ;;
        esac
    done
    return 1
}

join_wifi() {
    ssid=$(dialog --title='连接 WPA/WPA2 网络' --entry --entry-label='网络名称（SSID）' \
        --button='下一步:0' --button='返回:1') || return 0
    ssid_hex=$(printf '%s' "$ssid" | od -An -v -tx1 | tr -d ' \n')
    if [ -z "$ssid_hex" ] || [ "${#ssid_hex}" -gt 64 ]; then
        printf '%s\n' 'Wi-Fi 网络名称长度无效。' | message Wi-Fi
        return
    fi
    psk=$(dialog --title='Wi-Fi 密码' --entry --entry-label='WPA/WPA2 密码' --hide-text \
        --button='连接:0' --button='返回:1' | packaged wpa_passphrase "$ssid" 2>/dev/null | \
        awk '$1 ~ /^psk=[[:xdigit:]]+$/ && length($1) == 68 { print substr($1, 5) }')
    if [ "${#psk}" -ne 64 ]; then return; fi
    id=$(wifi_client add_network)
    case "$id" in
        ''|*[!0-9]*) printf '%s\n' '固件未分配网络配置。' | message Wi-Fi; return ;;
    esac
    if [ "$(wifi_client set_network "$id" ssid "$ssid_hex")" = OK ] &&
        printf '%s\n' "$psk" | "$DENIAL_WIFI_SECRET_HELPER" "$control/$iface" "$id" &&
        [ "$(wifi_client select_network "$id")" = OK ]; then
        return
    fi
    wifi_client remove_network "$id" >/dev/null || :
    printf '%s\n' '固件未接受新网络配置。' | message Wi-Fi
}

wifi() {
    if ! find_wifi; then
        printf '%s\n' '固件的 Wi-Fi 控制接口未就绪。请先在原系统打开 Wi-Fi。' | message Wi-Fi
        return
    fi
    while :; do
        choice=0
        status=$(wifi_client status)
        if printf '%s\n' "$status" | grep -Fxq wpa_state=INTERFACE_DISABLED; then
            printf '%s\n' '无线接口已关闭。' | \
                dialog --title="Wi-Fi ($iface)" --text-info --button='开启 Wi-Fi:5' \
                    --button='关闭:0' || choice=$?
        else
            printf '%s\n' "$status" | awk -F= '/^(ssid|wpa_state|ip_address|freq)=/ { print }' | \
                dialog --title="Wi-Fi ($iface)" --text-info --button='扫描:2' \
                    --button='已保存:3' --button='新网络:4' --button='关闭:0' || choice=$?
        fi
        case "$choice" in
            2)
                if [ "$(wifi_client scan)" = OK ]; then sleep 4; fi
                wifi_client scan_results | awk -F '\t' 'NR > 1 && NF >= 5 { print $5 "  " $3 " dBm" }' | message '附近网络'
                ;;
            3)
                id=$(wifi_client list_networks | awk -F '\t' 'NR > 1 && $1 ~ /^[0-9]+$/ { print $1; print $2; print $4 }' | \
                    dialog --list --title='已保存的 Wi-Fi' --column=ID --column=SSID --column=状态 --print-column=1 \
                        --separator='' --button='连接:0' --button='返回:1') || continue
                case "$id" in
                    ''|*[!0-9]*) continue ;;
                esac
                # Use the active firmware supplicant. Selecting a network is
                # temporary and does not overwrite its configuration file.
                if [ "$(wifi_client select_network "$id")" != OK ]; then
                    printf '%s\n' '固件未接受连接请求。' | message Wi-Fi
                fi
                ;;
            4) join_wifi ;;
            5)
                if ! enable_wifi; then
                    printf '%s\n' '无法开启无线接口。' | message Wi-Fi
                fi
                ;;
            *) return ;;
        esac
    done
}

camera_nodes() {
    for node in /dev/video[0-9]*; do
        [ -c "$node" ] || continue
        if camera_mode "$node" >/dev/null; then printf '%s\n' "$node"; fi
    done
}

camera_mode() {
    formats=$(packaged v4l2-ctl -d "$1" --list-formats 2>/dev/null) || return 1
    if printf '%s\n' "$formats" | grep -q "'MJPG'"; then
        printf '%s\n' MJPG
    elif [ "$camera_can_encode" = 1 ] &&
        printf '%s\n' "$formats" | grep -q "'NV12'"; then
        printf '%s\n' NV12
    else
        return 1
    fi
}

capture_photo() {
    case "$1" in
        MJPG)
            timeout -k 1 8 "$loader" --inhibit-cache --library-path "$libraries" "$desktop/usr/bin/v4l2-ctl" \
                -d "$node" --set-fmt-video=pixelformat=MJPG --stream-mmap=3 --stream-skip=3 \
                --stream-count=1 --stream-to="$photo"
            ;;
        NV12)
            timeout -k 1 8 gst-launch-1.0 -q v4l2src "device=$node" num-buffers=1 io-mode=mmap \
                ! video/x-raw,format=NV12 ! jpegenc snapshot=true ! filesink "location=$photo"
            ;;
    esac
}

camera() {
    camera_can_encode=0
    if command -v gst-launch-1.0 >/dev/null 2>&1 &&
        gst-inspect-1.0 v4l2src >/dev/null 2>&1 &&
        gst-inspect-1.0 jpegenc >/dev/null 2>&1; then
        camera_can_encode=1
    fi
    nodes=$(camera_nodes)
    if [ -z "$nodes" ]; then
        printf '%s\n' '没有发现支持拍照的 V4L2 视频输入。' | message 相机
        return
    fi
    node=$(printf '%s\n' "$nodes" | dialog --list --title='相机' --column='视频输入' \
        --separator='' --button='拍照:0' --button='返回:1') || return 0
    printf '%s\n' "$nodes" | grep -Fxq -- "$node" || return 0
    mode=$(camera_mode "$node") || return 0
    pictures=$XDG_DATA_HOME/Pictures
    mkdir -p "$pictures"
    photo=$(mktemp "$pictures/.camera.XXXXXX")
    trap 'rm -f -- "$photo"' EXIT
    if capture_photo "$mode" >/dev/null 2>&1 &&
        [ "$(od -An -N2 -tx1 "$photo" | tr -d ' \n')" = ffd8 ]; then
        target=$pictures/Camera-$(date +%Y%m%d-%H%M%S)-${photo##*.}.jpg
        mv "$photo" "$target"
        dialog --title='相机' --picture --filename="$target" --size=fit --button='关闭:0' || :
    else
        printf '%s\n' '相机没有返回照片，可能正在被固件使用。' | message 相机
    fi
}

while :; do
    choice=0
    dialog --title='设备工具' --form --button='Wi-Fi:2' --button='相机:3' --button='关闭:0' || choice=$?
    case "$choice" in
        2) wifi ;;
        3) camera ;;
        *) exit 0 ;;
    esac
done
