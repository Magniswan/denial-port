#!/bin/sh
set -eu

runtime=$DENIAL_PORT_RUNTIME
desktop=$DENIAL_PORT_DESKTOP
app=${0##*/}
case "$app" in
    localsend_app|yetease-music|piliplus|denial-app-fluffychat)
        # Resolve once so a subsequent install cannot change a running app's libraries.
        desktop=$(cd "$desktop" && pwd -P)
        if [ -d "${desktop%/*}/runtime" ]; then runtime=${desktop%/*}/runtime; fi
        export DENIAL_PORT_DESKTOP=$desktop DENIAL_PORT_RUNTIME=$runtime ;;
esac
libs=$desktop/usr/lib/aarch64-linux-gnu:$desktop/lib/aarch64-linux-gnu
export XDG_DATA_DIRS=$desktop/usr/share:$runtime/denial/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}
export GDK_BACKEND=wayland
export XKB_CONFIG_ROOT=$runtime/system/usr/share/X11/xkb
export XLOCALEDIR=$desktop/usr/share/X11/locale
if [ -r "$XDG_RUNTIME_DIR/denial-fonts.conf" ]; then
    export FONTCONFIG_FILE=$XDG_RUNTIME_DIR/denial-fonts.conf
fi
export GSETTINGS_SCHEMA_DIR=$desktop/usr/share/glib-2.0/schemas
if [ -r "$XDG_RUNTIME_DIR/denial-pixbuf-loaders.cache" ]; then
    export GDK_PIXBUF_MODULE_FILE=$XDG_RUNTIME_DIR/denial-pixbuf-loaders.cache
fi
export LIBGL_DRIVERS_PATH=$desktop/usr/lib/aarch64-linux-gnu/dri:$runtime/system/usr/lib/aarch64-linux-gnu/dri
export LIBGL_ALWAYS_SOFTWARE=1
export __EGL_VENDOR_LIBRARY_FILENAMES=$XDG_RUNTIME_DIR/denial-mesa-egl.json

case "$app" in
    localsend_app|yetease-music|piliplus|denial-app-fluffychat) exec >>"$XDG_RUNTIME_DIR/$app.log" 2>&1 ;;
esac
codec_path=
gpu_requested=1
case "$app" in
    localsend_app|yetease-music|denial-app-fluffychat|pen-hardware)
        query=$desktop/usr/lib/aarch64-linux-gnu/libgtk-3-0/gtk-query-immodules-3.0
        module=$desktop/usr/lib/aarch64-linux-gnu/gtk-3.0/3.0.0/immodules/im-wayland.so
        if [ -x "$query" ] && [ -r "$module" ]; then
            cache=$(mktemp "$XDG_RUNTIME_DIR/pen-immodules.XXXXXX")
            if LD_LIBRARY_PATH=$libs "$query" "$module" >"$cache"; then
                mv "$cache" "$XDG_RUNTIME_DIR/pen-immodules.cache"
                export GTK_IM_MODULE_FILE=$XDG_RUNTIME_DIR/pen-immodules.cache GTK_IM_MODULE=wayland
            else
                rm -f "$cache"
            fi
        fi ;;
esac
case "$app" in
    denial-settings)
        if [ "${DENIAL_DEFER_WELCOME:-0}" = 1 ] && [ "$#" -eq 2 ] &&
           [ "$1" = --welcome ] && [ "$2" = --autostart ]; then
            echo 'DENIAL_WELCOME deferred because the output is smaller than the Welcome window'
            exit 0
        fi
        export VK_DRIVER_FILES="$XDG_RUNTIME_DIR/denial-lavapipe.json"
        export VK_ICD_FILENAMES=$VK_DRIVER_FILES
        export LP_NUM_THREADS=${DENIAL_SOFTWARE_RENDER_THREADS:-2}
        system_libs=$runtime/system/usr/lib/aarch64-linux-gnu
        loader=$system_libs/ld-linux-aarch64.so.1
        settings=$runtime/denial/usr/lib/denial-apps/settings
        settings_libs=$libs:$system_libs:$runtime/system/lib/aarch64-linux-gnu
        export DENIAL_SETTINGS_LOG=$XDG_RUNTIME_DIR/settings-wgpu.log
        : >"$DENIAL_SETTINGS_LOG"
        bridge=${DENIAL_SETTINGS_GPU_DIR:-}
        gpu=${DENIAL_SETTINGS_GPU_LIBS:-}
        if [ -n "$gpu" ] && [ -r "$gpu/libpen-mali-gbm-compat.so" ]; then
            # Y02's g29p1 supplies Wayland EGL directly.
            if (
                unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES LIBGL_DRIVERS_PATH
                timeout -k 1 5 "$loader" --inhibit-cache --library-path "$gpu:$settings_libs" \
                    "$DENIAL_SETTINGS_EGL_CHECK"
            ) >"$XDG_RUNTIME_DIR/settings-egl-check.log" 2>&1; then
                unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES LIBGL_DRIVERS_PATH
                export VK_DRIVER_FILES=/dev/null VK_ICD_FILENAMES=/dev/null
                echo 'gpu=y02-wayland' >"$XDG_RUNTIME_DIR/settings-renderer"
                exec "$loader" --inhibit-cache --library-path "$gpu:$settings_libs" "$settings" "$@"
            fi
            echo 'Y02 Wayland EGL probe failed' >&2
            exit 1
        fi
        if [ -n "$bridge" ] && [ -r "$bridge/libEGL.so.1" ] &&
           [ -r "$gpu/libwpe-mali-gbm-compat.so" ] &&
           [ -x "${DENIAL_SETTINGS_EGL_CHECK:-}" ]; then
            gpu_libs=$bridge:$gpu:$settings_libs
            # Make the vendor global before its RTLD_NEXT compatibility shim
            # is used. A probe opened with RTLD_LOCAL otherwise cannot resolve
            # gbm_create_device through the preloaded shim.
            gpu_preload=$bridge/libEGL.so.1:$gpu/libwpe-mali-gbm-compat.so:$gpu/libmali_hook.so.1:$gpu/libmali.so.1
            if (
                unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES LD_LIBRARY_PATH LD_PRELOAD
                timeout -k 1 5 "$loader" --inhibit-cache --preload "$gpu_preload" \
                    --library-path "$gpu_libs" "$DENIAL_SETTINGS_EGL_CHECK"
            ) >"$XDG_RUNTIME_DIR/settings-egl-check.log" 2>&1; then
                if (
                    unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES LD_LIBRARY_PATH LD_PRELOAD
                    # This firmware's Vulkan driver has no Wayland surface.
                    # With Vulkan unavailable, GPUI selects its GLES backend.
                    export VK_DRIVER_FILES=/dev/null VK_ICD_FILENAMES=/dev/null
                    export RUST_BACKTRACE=1
                    export RUST_LOG=${RUST_LOG:-info,wgpu_hal=info,wgpu_core=info}
                    echo 'gpu=gbm-dmabuf' >"$XDG_RUNTIME_DIR/settings-renderer"
                    exec "$loader" --inhibit-cache --preload "$gpu_preload" \
                        --library-path "$gpu_libs" "$settings" "$@"
                ) >"$XDG_RUNTIME_DIR/settings-app-gpu.log" 2>&1; then
                    exit 0
                else
                    status=$?
                    case "$status" in 129|130|137|143) exit "$status" ;; esac
                    printf 'Settings GBM GLES exited (%s), using software\n' "$status" \
                        >>"$XDG_RUNTIME_DIR/settings-egl-check.log"
                fi
            else
                printf 'Settings GBM GLES probe failed (%s)\n' "$?" >>"$XDG_RUNTIME_DIR/settings-egl-check.log"
            fi
        fi
        mali=${DENIAL_SETTINGS_MALI_DIR:-}
        if [ -n "$mali" ] && [ -r "$mali/mali/libEGL.so.1" ] &&
            [ -x "${DENIAL_SETTINGS_EGL_CHECK:-}" ]; then
            gpu_libs=$mali/mali:$mali:$settings_libs
            if (
                unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES
                timeout -k 1 3 "$loader" --inhibit-cache --library-path "$gpu_libs" \
                    "$DENIAL_SETTINGS_EGL_CHECK"
            ) >"$XDG_RUNTIME_DIR/settings-egl-check.log" 2>&1; then
                if (
                    unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES
                    exec "$loader" --inhibit-cache --library-path "$gpu_libs" "$settings" "$@"
                ); then
                    exit 0
                else
                    status=$?
                    case "$status" in 129|130|137|143) exit "$status" ;; esac
                    printf 'Settings exited with Mali EGL (%s), retrying with software\n' "$status" \
                        >>"$XDG_RUNTIME_DIR/settings-egl-check.log"
                fi
            else
                printf 'Mali Wayland EGL probe failed (%s)\n' "$?" \
                    >>"$XDG_RUNTIME_DIR/settings-egl-check.log"
            fi
        fi
        echo 'software=lavapipe' >"$XDG_RUNTIME_DIR/settings-renderer"
        exec "$loader" --inhibit-cache --library-path "$settings_libs" "$settings" "$@"
        ;;
    denial-app-fluffychat)
        app=fluffychat
        bundle=$desktop/opt/fluffychat
        export PATH=$bundle/bin:$PATH
        libs=$libs:${desktop%/*}/components/mpv-2/lib:${desktop%/*}/components/webkitgtk-4.1/lib
        export WEBKIT_EXEC_PATH=${desktop%/*}/components/webkitgtk-4.1/webkit2gtk-4.1
        export GTK_CSD=0
        export GTK_USE_PORTAL=0
        case ${LANG:-C} in C|C.*|POSIX) export LANG=zh_CN.UTF-8 LANGUAGE=zh_CN ;; esac
        mkdir -p "$HOME/Documents" "$HOME/Downloads"
        ;;
    localsend_app)
        bundle=$desktop/opt/localsend_app
        ;;
    yetease-music)
        bundle=$desktop/opt/yeteasemusic
        if [ -d "$bundle/alsa-lib" ]; then export ALSA_PLUGIN_DIR=$bundle/alsa-lib; fi
        export YETEASE_DATA_DIR=${YETEASE_DATA_DIR:-$XDG_DATA_HOME/yeteasemusic}
        mkdir -p "$YETEASE_DATA_DIR"
        ;;
    piliplus)
        bundle=$desktop/opt/piliplus
        codec_path=$bundle/rk-codecs:
        # Without the firmware MPP node use the normal mpv/FFmpeg libraries.
        if [ -r "${DENIAL_SETTINGS_GPU_LIBS:-}/libpen-mali-gbm-compat.so" ] && [ ! -c /dev/mpp_service ]; then
            codec_path=${desktop%/*}/components/mpv-2/lib:
        fi
        gpu_requested=${PILIPLUS_GPU:-1}
        export PILIPLUS_PEN=1
        export PATH=$bundle/bin:$PATH
        # GTK's compiled-in module cache points at /usr/lib on this firmware.
        # Register the private Wayland IM module so editor focus reaches the OSK.
        query=$desktop/usr/lib/aarch64-linux-gnu/libgtk-3-0/gtk-query-immodules-3.0
        module=$desktop/usr/lib/aarch64-linux-gnu/gtk-3.0/3.0.0/immodules/im-wayland.so
        if [ -x "$query" ] && [ -r "$module" ]; then
            LD_LIBRARY_PATH=$codec_path$bundle/lib:$libs "$query" "$module" >"$XDG_RUNTIME_DIR/piliplus-immodules.cache"
            export GTK_IM_MODULE_FILE=$XDG_RUNTIME_DIR/piliplus-immodules.cache
            export GTK_IM_MODULE=wayland
        fi
        mkdir -p "$HOME/Documents" "$HOME/Downloads"
        if [ ! -e "$XDG_CONFIG_HOME/user-dirs.dirs" ]; then
            printf 'XDG_DOCUMENTS_DIR="%s/Documents"\nXDG_DOWNLOAD_DIR="%s/Downloads"\n' "$HOME" "$HOME" \
                >"$XDG_CONFIG_HOME/user-dirs.dirs"
        fi
        [ ! -d "$bundle/alsa-lib" ] || export ALSA_PLUGIN_DIR=$bundle/alsa-lib
        ;;
    pen-hardware)
        exec /bin/sh "$DENIAL_PORT_HARDWARE" "$@"
        ;;
    *) exit 2 ;;
esac
# Split installations keep native dependencies such as libasound.so.2 here.
# The bundle and desktop keep precedence over common copies.
common=${desktop%/*}/components/linux-arm64-libs/lib
if [ -d "$common" ]; then libs=$libs:$common; fi
export LD_LIBRARY_PATH=$codec_path$bundle/lib:$libs
if [ "$app" = fluffychat ]; then "$bundle/bin/start-keyring"; fi
bridge=${DENIAL_SETTINGS_GPU_DIR:-}
gpu=${DENIAL_SETTINGS_GPU_LIBS:-}
probe=${DENIAL_SETTINGS_EGL_CHECK:-}
# g29p1 exposes Wayland EGL directly. Probe GTK before selecting it, and
# keep the software path available without injecting Orange's vendor hooks.
if [ "$gpu_requested" = 1 ] && [ "${FLUTTER_LINUX_RENDERER:-}" != software ] &&
   [ -n "$gpu" ] && [ -r "$gpu/libpen-mali-gbm-compat.so" ] && [ -x "$probe" ]; then
    if (
        unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES LIBGL_DRIVERS_PATH LD_PRELOAD
        timeout -k 1 5 env GDK_GL=gles LD_LIBRARY_PATH="$gpu:$LD_LIBRARY_PATH" "$probe" --gtk
    ) >"$XDG_RUNTIME_DIR/$app-egl.log" 2>&1; then
        unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES LIBGL_DRIVERS_PATH LD_PRELOAD
        export GDK_GL=gles LD_LIBRARY_PATH=$gpu:$LD_LIBRARY_PATH
        echo "DENIAL_FLUTTER app=$app selected=mali-gles"
        exec "$bundle/$app" "$@"
    fi
    export FLUTTER_LINUX_RENDERER=software
fi
if [ "$gpu_requested" = 1 ] && [ "${FLUTTER_LINUX_RENDERER:-}" != software ] &&
   [ -n "$bridge" ] && [ -r "$bridge/libEGL.so.1" ] && [ -r "$bridge/libwayland-egl.so.1" ] &&
   [ -n "$gpu" ] && [ -r "$gpu/libwpe-mali-gbm-compat.so" ] &&
   [ -r "$gpu/libmali_hook.so.1" ] && [ -r "$gpu/libmali.so.1" ]; then
    flutter_libs=$bridge:$gpu:$LD_LIBRARY_PATH
    preload=$bridge/libEGL.so.1:$gpu/libwpe-mali-gbm-compat.so:$gpu/libmali_hook.so.1:$gpu/libmali.so.1
    if [ "$app" = piliplus ] || (
        unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES
        [ -x "$probe" ] || exit 127
        timeout -k 1 5 env GDK_GL=gles LD_LIBRARY_PATH="$flutter_libs" LD_PRELOAD="$preload" "$probe" --gtk
    ) >"$XDG_RUNTIME_DIR/$app-egl.log" 2>&1; then
        unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES
        export GDK_GL=gles LD_LIBRARY_PATH=$flutter_libs LD_PRELOAD=$preload
        echo "DENIAL_FLUTTER app=$app selected=mali-gles"
        # GTK Flutter locates the AOT data relative to /proc/self/exe.
        exec "$bundle/$app" "$@"
    else
        echo "DENIAL_FLUTTER app=$app gtk-egl-check=$?"
    fi
fi
if [ "$app" != piliplus ]; then
    export FLUTTER_LINUX_RENDERER=software
    export LP_NUM_THREADS=${DENIAL_SOFTWARE_RENDER_THREADS:-2}
    echo "DENIAL_FLUTTER app=$app selected=flutter-software"
fi
exec "$bundle/$app" "$@"
