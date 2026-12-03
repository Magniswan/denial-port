#!/bin/sh

welcome_window_exceeds_output() {
    # The upstream Welcome toplevel has a 900x648 logical size.
    awk -v width="$1" -v height="$2" -v rotation="$3" -v scale="$4" '
        BEGIN {
            if (width <= 0 || height <= 0 || scale <= 0) exit 1
            if (rotation == 90 || rotation == 270) {
                temp = width
                width = height
                height = temp
            }
            exit !(width < 900 * scale || height < 648 * scale)
        }
    '
}

setup_desktop_apps() {
    desktop=$state/desktop-apps
    if [ ! -f "$desktop/desktop-runtime-version" ]; then
        echo 'DENIAL_APPS desktop add-on is unavailable'
        return 0
    fi
    export DENIAL_PORT_DESKTOP=$desktop DENIAL_PORT_RUNTIME=$runtime
    export DENIAL_SETTINGS_EGL_CHECK=$assets/settings-egl-check
    export DENIAL_SETTINGS_GPU_DIR=$assets/settings-gpu
    export DENIAL_SETTINGS_GPU_LIBS=$MALI_LIB
    export DENIAL_SETTINGS_DRM_DEVICE=$card
    chmod 700 "$DENIAL_SETTINGS_EGL_CHECK"
    bin=$XDG_RUNTIME_DIR/denial-bin
    mkdir -p "$bin"
    for name in denial-settings localsend_app kruftle pen-notes pen-hardware; do
        ln -sf "$assets/desktop-app.sh" "$bin/$name"
    done
    chmod 700 "$assets/desktop-app.sh"
    export PATH=$bin:$PATH
    export DENIAL_SETTINGS_BINARY=$bin/denial-settings
    export XDG_DATA_DIRS=$desktop/usr/share:$runtime/denial/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}
    mkdir -p "$XDG_DATA_HOME/applications"
    settings_icon=$runtime/denial/usr/share/icons/hicolor/512x512/apps/org.denialwm.Settings.png
    sed -e "s|^Exec=.*|Exec=$bin/denial-settings|" -e "s|^TryExec=.*|TryExec=$bin/denial-settings|" \
        -e "s|^Icon=.*|Icon=$settings_icon|" \
        "$runtime/denial/usr/share/applications/org.denialwm.Settings.desktop" \
        >"$XDG_DATA_HOME/applications/org.denialwm.Settings.desktop"
    sed -e "s|^Exec=.*|Exec=$bin/denial-settings --welcome|" -e "s|^TryExec=.*|TryExec=$bin/denial-settings|" \
        "$runtime/denial/usr/share/applications/org.denialwm.Welcome.desktop" \
        >"$XDG_DATA_HOME/applications/org.denialwm.Welcome.desktop"
    for entry in localsend_app:localsend_app kruftle:com.dizitart.kruftle; do
        name=${entry%:*}
        id=${entry#*:}
        case "$name" in
            localsend_app) icon=$desktop/opt/localsend_app/data/flutter_assets/assets/img/logo-128.png ;;
            kruftle) icon=$desktop/usr/lib/kruftle/data/flutter_assets/assets/icon/kruftle-512.png ;;
        esac
        if [ -r "$icon" ]; then icon_option="s|^Icon=.*|Icon=$icon|"; else icon_option=; fi
        sed -e "s|^Exec=[^[:space:]]*|Exec=$bin/$name|" -e "s|^TryExec=.*|TryExec=$bin/$name|" -e "$icon_option" \
            "$desktop/usr/share/applications/$id.desktop" >"$XDG_DATA_HOME/applications/$id.desktop"
    done
    if [ -x "$desktop/opt/pen-notes/bin/pen-wayland" ]; then
        export DENIAL_OSK_PINYIN=$desktop/opt/pen-notes/data/flutter_assets/assets/pinyin.tsv
        cat >"$XDG_DATA_HOME/applications/pen.notes.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Notes
Name[zh_CN]=随手记
Exec=$bin/pen-notes
TryExec=$bin/pen-notes
Icon=$desktop/usr/share/icons/Adwaita/48x48/legacy/accessories-text-editor.png
StartupWMClass=pen.notes
Categories=Utility;
EOF
    fi
    if [ -x "$desktop/usr/bin/yad" ]; then
        chmod 700 "$assets/pen-hardware.sh"
        chmod 700 "$assets/wpa-set-psk"
        export DENIAL_PORT_HARDWARE=$assets/pen-hardware.sh
        export DENIAL_WIFI_SECRET_HELPER=$assets/wpa-set-psk
        cat >"$XDG_DATA_HOME/applications/pen.hardware.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Device Hardware
Name[zh_CN]=设备工具
Exec=$bin/pen-hardware
TryExec=$bin/pen-hardware
Icon=$settings_icon
Categories=Settings;HardwareSettings;
EOF
    fi
    export XLOCALEDIR=$desktop/usr/share/X11/locale
    lib=$desktop/usr/lib/aarch64-linux-gnu
    sed "s|/usr/lib/aarch64-linux-gnu/libvulkan_lvp.so|$lib/libvulkan_lvp.so|" \
        "$desktop/usr/share/vulkan/icd.d/lvp_icd.aarch64.json" >"$XDG_RUNTIME_DIR/denial-lavapipe.json"
    printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s/libEGL_mesa.so.0"}}\n' "$lib" \
        >"$XDG_RUNTIME_DIR/denial-mesa-egl.json"
    sed -e "/<\/fontconfig>/i\  <dir>$desktop/usr/share/fonts</dir>" \
        -e "/<\/fontconfig>/i\  <dir>$desktop/opt/pen-notes/data/flutter_assets/fonts</dir>" "$assets/fonts.conf" \
        >"$XDG_RUNTIME_DIR/denial-fonts.conf"
    export FONTCONFIG_FILE=$XDG_RUNTIME_DIR/denial-fonts.conf
    if [ -r "$desktop/pixbuf-loaders.cache" ]; then
        sed "s|/usr/lib/aarch64-linux-gnu/gdk-pixbuf|$lib/gdk-pixbuf|g" "$desktop/pixbuf-loaders.cache" \
            >"$XDG_RUNTIME_DIR/denial-pixbuf-loaders.cache"
    fi
}

start_session_bus() {
    bus_pid=
    [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] || return 0
    command -v dbus-daemon >/dev/null || return 0
    bus_socket=$XDG_RUNTIME_DIR/denial-bus-$$
    dbus-daemon --session --nofork --address "unix:path=$bus_socket" &
    bus_pid=$!
    for attempt in 1 2 3 4 5 6 7 8 9 10; do
        if [ -S "$bus_socket" ]; then
            export DBUS_SESSION_BUS_ADDRESS=unix:path=$bus_socket
            return 0
        fi
        sleep 0.1
    done
}

stop_session_bus() {
    if [ -n "${bus_pid:-}" ]; then
        kill "$bus_pid" 2>/dev/null || :
        wait "$bus_pid" 2>/dev/null || :
    fi
}
