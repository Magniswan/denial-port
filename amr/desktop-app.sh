#!/bin/sh
set -eu

runtime=$DENIAL_PORT_RUNTIME
desktop=$DENIAL_PORT_DESKTOP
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

app=${0##*/}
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
        exec "$loader" --inhibit-cache --library-path "$settings_libs" "$settings" "$@"
        ;;
    localsend_app)
        bundle=$desktop/opt/localsend_app
        export GDK_GL=${GDK_GL:-gles}
        ;;
    kruftle) bundle=$desktop/usr/lib/kruftle ;;
    pen-notes)
        bundle=$desktop/opt/pen-notes
        export LD_LIBRARY_PATH=$bundle/lib:$libs
        export LP_NUM_THREADS=${DENIAL_SOFTWARE_RENDER_THREADS:-2}
        mkdir -p "$XDG_DATA_HOME/pen-notes"
        export PEN_NOTES_FILE=$XDG_DATA_HOME/pen-notes/note.txt
        exec "$bundle/bin/pen-wayland" "--bundle=$bundle" --app-id=pen.notes --fullscreen "$@"
        ;;
    pen-hardware)
        exec /bin/sh "$DENIAL_PORT_HARDWARE" "$@"
        ;;
    *) exit 2 ;;
esac
export LD_LIBRARY_PATH=$bundle/lib:$libs
exec "$bundle/$app" "$@"
