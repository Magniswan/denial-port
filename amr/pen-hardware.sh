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
    packaged yad --center --width=248 --height=180 "$@"
}

message() {
    dialog --title="$1" --text-info --wrap --button='Close:0' || :
}

# wpa_cli 会把非 ASCII 的 SSID 转义成 \xNN，显示前还原成正常字符
unescape_wifi() {
    while IFS= read -r line; do
        printf '%b\n' "$line"
    done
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
            # P2P 管理接口（p2p-dev-*）也响应 PING，但它不是站点接口，
            # 选中它会让扫描和连接全部落空。只接受真实存在的网络接口。
            case "$iface" in p2p-*|'') continue ;; esac
            [ -e "/sys/class/net/$iface" ] || continue
            [ -z "${DENIAL_WIFI_INTERFACE:-}" ] || [ "$iface" = "$DENIAL_WIFI_INTERFACE" ] || continue
            if [ "$(wifi_client ping 2>/dev/null)" = PONG ]; then return 0; fi
        done
        [ -z "${DENIAL_WPA_CONTROL_DIR:-}" ] || break
    done
    return 1
}

enable_wifi() {
    if [ -c /dev/bes2600 ] && command -v hal-wifi >/dev/null 2>&1 &&
        ( . "$(dirname "$0")/device-profile.sh" && pen_matches && [ "$pen_wifi" = bes2600 ] ); then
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
    ssid=$(dialog --title='Connect WPA/WPA2' --entry --entry-label='SSID' \
        --button='Next:0' --button='Back:1') || return 0
    ssid_hex=$(printf '%s' "$ssid" | od -An -v -tx1 | tr -d ' \n')
    if [ -z "$ssid_hex" ] || [ "${#ssid_hex}" -gt 64 ]; then
        printf '%s\n' 'Wi-Fi 网络名称长度无效。' | message Wi-Fi
        return
    fi
    psk=$(dialog --title='Wi-Fi password' --entry --entry-label='Password' --hide-text \
        --button='Connect:0' --button='Back:1' | packaged wpa_passphrase "$ssid" 2>/dev/null | \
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
                dialog --title="Wi-Fi ($iface)" --text-info --button='Wi-Fi on:5' \
                    --button='Close:0' || choice=$?
        else
            printf '%s\n' "$status" | awk -F= '/^(ssid|wpa_state|ip_address|freq)=/ { print }' | \
                dialog --title="Wi-Fi ($iface)" --text-info --button='Scan:2' \
                    --button='Saved:3' --button='New:4' --button='Close:0' || choice=$?
        fi
        case "$choice" in
            2)
                if [ "$(wifi_client scan)" = OK ]; then sleep 4; fi
                # 只显示本次扫描收到的网络：按 SSID 去重取最强信号，跳过隐藏网络
                wifi_client scan_results | awk -F '\t' '
                    NR > 1 && NF >= 5 && $5 != "" {
                        level = $3 + 0
                        if (!($5 in best) || level > best[$5]) best[$5] = level
                    }
                    END { for (ssid in best) printf "%s\t%s\n", ssid, best[ssid] }' |
                    sort -t '	' -k2 -n -r |
                    awk -F '\t' '{ printf "%s  %s dBm\n", $1, $2 }' |
                    unescape_wifi | message 'Nearby'
                ;;
            3)
                # 只列出当前连接的和本次扫描范围内的已保存网络，不铺全部历史
                in_range=$(wifi_client scan_results | awk -F '\t' 'NR > 1 && NF >= 5 && $5 != "" { print $5 }')
                current_ssid=$(wifi_client status | sed -n 's/^ssid=//p')
                export DENIAL_WIFI_IN_RANGE="$in_range" DENIAL_WIFI_CURRENT="$current_ssid"
                id=$(wifi_client list_networks | awk -F '\t' '
                    BEGIN {
                        n = split(ENVIRON["DENIAL_WIFI_IN_RANGE"], live, "\n")
                        for (i = 1; i <= n; ++i) if (live[i] != "") seen[live[i]] = 1
                        cur = ENVIRON["DENIAL_WIFI_CURRENT"]
                    }
                    NR > 1 && $1 ~ /^[0-9]+$/ && ($2 == cur || ($2 in seen)) { print $1; print $2; print $4 }' | \
                    unescape_wifi | \
                    dialog --list --title='Saved Wi-Fi' --column=ID --column=SSID --column=State --print-column=1 \
                        --separator='' --button='Connect:0' --button='Back:1') || continue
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
    node=$(printf '%s\n' "$nodes" | dialog --list --title='Camera' --column='Video input' \
        --separator='' --button='Capture:0' --button='Back:1') || return 0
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
        dialog --title='Camera' --picture --filename="$target" --size=fit --button='Close:0' || :
    else
        printf '%s\n' '相机没有返回照片，可能正在被固件使用。' | message 相机
    fi
}

# 屏幕方向：写进安装根的 hardware.conf，退出桌面再进入生效。
denial_state_dir() {
    dir=$(dirname "${DENIAL_COMPOSITOR_BINARY:-/userdisk/denial/current/denial-command.sh}")
    (cd "$dir/../.." 2>/dev/null && pwd) || printf '/userdisk/denial\n'
}

screen_orientation() {
    conf=$(denial_state_dir)/hardware.conf
    current=$(sed -n 's/^DENIAL_PANEL_ORIENTATION=//p' "$conf" 2>/dev/null | head -1)
    [ -n "$current" ] || current=90
    choice=$(printf '%s\n' '横向 90°' '横向 270°' '竖向 266x960' '跟随固件' \
        | dialog --title="Screen direction ($current)" --list --column='Direction' --separator='') || return 0
    case "$choice" in
        '横向 90°') value=90 ;;
        '横向 270°') value=270 ;;
        '竖向 266x960') value=portrait ;;
        '跟随固件') value=firmware ;;
        *) return 0 ;;
    esac
    mkdir -p "${conf%/*}"
    [ -e "$conf" ] || : >"$conf"
    grep -v '^DENIAL_PANEL_ORIENTATION=' "$conf" >"$conf.new" 2>/dev/null || : >"$conf.new"
    printf 'DENIAL_PANEL_ORIENTATION=%s\n' "$value" >>"$conf.new"
    mv -f "$conf.new" "$conf"
    printf '已设为 %s。\n请按 Home 退出桌面后再进入，方向才会生效。\n' "$value" | message 屏幕方向
}

session_password() {
    status=$(printf '%s\n' status | "$DENIAL_COMPOSITOR_BINARY" --pen-session-password) || {
        printf '%s\n' '暂时无法读取锁屏状态。' | message 锁屏密码
        return
    }
    old=
    if [ "$status" = configured ]; then
        action=$(printf '%s\n' 修改密码 移除密码 | dialog --title='Lock password' --list --column='Action' --separator='') || return 0
        old=$(dialog --title='Lock password' --entry --entry-label='Current password' --hide-text) || return 0
        if [ "$action" = 移除密码 ]; then
            if printf '%s\n' clear "$old" | "$DENIAL_COMPOSITOR_BINARY" --pen-session-password; then
                result='已移除锁屏密码。'
            else
                result='未移除。请检查当前密码，并先在设置中移除 PIN。'
            fi
            unset old
            printf '%s\n' "$result" | message 锁屏密码
            return
        fi
    fi
    new=$(dialog --title='Set lock password' --entry --entry-label='New password' --hide-text) || { unset old; return 0; }
    confirm=$(dialog --title='Confirm lock password' --entry --entry-label='Confirm password' --hide-text) || { unset old new; return 0; }
    if printf '%s\n' set "$old" "$new" "$confirm" | "$DENIAL_COMPOSITOR_BINARY" --pen-session-password; then
        result='已保存，下次锁屏或进入 Denial 时生效。'
    else
        result='密码未更改。请检查原密码、长度和两次输入。'
    fi
    unset old new confirm
    printf '%s\n' "$result" | message 锁屏密码
}

while :; do
    choice=0
    choice=$(printf '%s\n' Wi-Fi 相机 锁屏密码 屏幕方向 | dialog --title='Pen Tools' --list --column='Item' --separator='' --button='Open:0' --button='Close:1') || exit 0
    case "$choice" in
        Wi-Fi) wifi ;;
        相机) camera ;;
        锁屏密码) session_password ;;
        屏幕方向) screen_orientation ;;
        *) exit 0 ;;
    esac
done
