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

sync_catalog_app_entries() (
    desktop=$1 bin=$2
    if [ -x "$desktop/opt/localsend_app/localsend_app" ]; then
        cat >"$XDG_DATA_HOME/applications/localsend_app.desktop".next <<EOF
[Desktop Entry]
Type=Application
Name=LocalSend
Exec=$bin/localsend_app %U
TryExec=$bin/localsend_app
Icon=$desktop/opt/localsend_app/data/flutter_assets/assets/img/logo-128.png
StartupWMClass=org.localsend.localsend_app
Categories=Network;FileTransfer;Utility;
EOF
        mv -f "$XDG_DATA_HOME/applications/localsend_app.desktop".next "$XDG_DATA_HOME/applications/localsend_app.desktop"
    else
        rm -f "$XDG_DATA_HOME/applications/localsend_app.desktop"
    fi
    music_entry=$XDG_DATA_HOME/applications/io.github.gloridust.YetEaseMusic.desktop
    if [ -x "$desktop/opt/yeteasemusic/yetease-music" ]; then
        cat >"$music_entry".next <<EOF
[Desktop Entry]
Type=Application
Name=YetEaseMusic
Exec=$bin/yetease-music
TryExec=$bin/yetease-music
Icon=$desktop/opt/yeteasemusic/data/app_icon.png
StartupWMClass=io.github.gloridust.YetEaseMusic
Categories=AudioVideo;Audio;Music;
EOF
        mv -f "$music_entry".next "$music_entry"
    else
        rm -f "$music_entry"
    fi
    if [ -x "$desktop/opt/piliplus/piliplus" ]; then
        cat >"$XDG_DATA_HOME/applications/piliplus.desktop".next <<EOF
[Desktop Entry]
Type=Application
Name=PiliPlus
Exec=$bin/piliplus
TryExec=$bin/piliplus
Icon=$desktop/opt/piliplus/icon.png
StartupWMClass=com.example.piliplus
Categories=AudioVideo;Video;
EOF
        mv -f "$XDG_DATA_HOME/applications/piliplus.desktop".next "$XDG_DATA_HOME/applications/piliplus.desktop"
    else
        rm -f "$XDG_DATA_HOME/applications/piliplus.desktop"
    fi
)

setup_desktop_apps() {
    desktop=$assets/desktop-apps
    if [ ! -f "$desktop/desktop-runtime-version" ]; then
        echo 'DENIAL_APPS desktop add-on is unavailable'
        return 0
    fi
    export DENIAL_PORT_DESKTOP=$desktop DENIAL_PORT_RUNTIME=$runtime
    if [ -r "$assets/gtk-file-chooser.so" ]; then
        export GTK3_MODULES="$assets/gtk-file-chooser.so${GTK3_MODULES:+:$GTK3_MODULES}"
    fi
    if [ -r "$assets/app-center/bridge.sh" ] && [ -f "$state/current/catalog.json" ]; then
        export DENIAL_APP_CENTER=$assets/app-center/bridge.sh
        export DENIAL_PORT_DESKTOP=$state/current/desktop-apps
        # Old launchers prepend the originally selected release to PATH.
        PATH=${PATH#"$desktop/bin:"}
    fi
    unset DENIAL_PEN_SESSION_AUTH DENIAL_PEN_VOLUME_HELPER
    if [ "$pen_sessionAuth" = 1 ]; then
        export DENIAL_PEN_SESSION_AUTH=1
    fi
    if [ -x /usr/bin/sys_config ] && [ -x /usr/bin/hal-audio ] &&
       [ -x "$assets/pen-system-volume.sh" ] &&
       [ "$pen_volume" = firmware ]; then
        export DENIAL_PEN_VOLUME_HELPER=$assets/pen-system-volume.sh
    fi
    # The browser's private EGL bridges require Orange's vendor hooks.
    if [ "$pen_gpu" = y02 ]; then export DENIAL_WEB_RENDERER=software; fi
    export DENIAL_SETTINGS_EGL_CHECK=$assets/settings-egl-check
    export DENIAL_SETTINGS_GPU_DIR=$assets/settings-gpu
    export DENIAL_SETTINGS_GPU_LIBS=$MALI_LIB
    export DENIAL_SETTINGS_DRM_DEVICE=$card
    export DENIAL_PEN_WIFI_HELPER=$assets/pen-wifi.sh
    export DENIAL_WIFI_SECRET_HELPER=$assets/wpa-set-psk
    chmod 700 "$DENIAL_SETTINGS_EGL_CHECK"
    bin=$XDG_RUNTIME_DIR/denial-bin
    mkdir -p "$bin"
    for name in denial-settings piliplus pen-hardware localsend_app yetease-music; do
        ln -sf "$assets/desktop-app.sh" "$bin/$name"
    done
    chmod 700 "$assets/desktop-app.sh"
    export PATH=$bin:$DENIAL_PORT_DESKTOP/bin:$PATH
    export DENIAL_SETTINGS_BINARY=$bin/denial-settings
    export XDG_DATA_DIRS=$DENIAL_PORT_DESKTOP/usr/share:$runtime/denial/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}
    mkdir -p "$XDG_DATA_HOME/applications"
    settings_icon=$runtime/denial/usr/share/icons/hicolor/512x512/apps/org.denialwm.Settings.png
    sed -e "s|^Exec=.*|Exec=$bin/denial-settings|" -e "s|^TryExec=.*|TryExec=$bin/denial-settings|" \
        -e "s|^Icon=.*|Icon=$settings_icon|" \
        "$runtime/denial/usr/share/applications/org.denialwm.Settings.desktop" \
        >"$XDG_DATA_HOME/applications/org.denialwm.Settings.desktop"
    sed -e "s|^Exec=.*|Exec=$bin/denial-settings --welcome|" -e "s|^TryExec=.*|TryExec=$bin/denial-settings|" \
        "$runtime/denial/usr/share/applications/org.denialwm.Welcome.desktop" \
        >"$XDG_DATA_HOME/applications/org.denialwm.Welcome.desktop"
    # Keep dictionary data available to the shell keyboard without reinstalling
    # the retired Notes application or its launcher.
    if [ -r "$desktop/share/pen-keyboard/pinyin.tsv" ]; then
        export DENIAL_OSK_PINYIN=$desktop/share/pen-keyboard/pinyin.tsv
    elif [ -r "$desktop/opt/pen-notes/data/flutter_assets/assets/pinyin.tsv" ]; then
        export DENIAL_OSK_PINYIN=$desktop/opt/pen-notes/data/flutter_assets/assets/pinyin.tsv
    fi
    for id in com.dizitart.kruftle pen.notes yad-icon-browser; do
        printf '[Desktop Entry]\nType=Application\nName=Removed application\nHidden=true\n' \
            >"$XDG_DATA_HOME/applications/$id.desktop"
    done
    sync_catalog_app_entries "$desktop" "$bin"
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
    # These locales include the same Unicode table via an absolute /usr path.
    # Keep lookup inside the private runtime, while respecting user overrides.
    case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in
        zh_CN.*|en_US.*)
            if [ -z "${XCOMPOSEFILE:-}" ] && [ ! -f "$HOME/.XCompose" ] &&
               [ -r "$XLOCALEDIR/en_US.UTF-8/Compose" ]; then
                export XCOMPOSEFILE=$XLOCALEDIR/en_US.UTF-8/Compose
            fi
            ;;
    esac
    lib=$desktop/usr/lib/aarch64-linux-gnu
    sed "s|/usr/lib/aarch64-linux-gnu/libvulkan_lvp.so|$lib/libvulkan_lvp.so|" \
        "$desktop/usr/share/vulkan/icd.d/lvp_icd.aarch64.json" >"$XDG_RUNTIME_DIR/denial-lavapipe.json"
    printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s/libEGL_mesa.so.0"}}\n' "$lib" \
        >"$XDG_RUNTIME_DIR/denial-mesa-egl.json"
    sed -e "/<\/fontconfig>/i\  <dir>$desktop/usr/share/fonts</dir>" \
        -e "/<\/fontconfig>/i\  <dir>$runtime/share/fonts</dir>" "$assets/fonts.conf" \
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
