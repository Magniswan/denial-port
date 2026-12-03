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
        exec "$system_libs/ld-linux-aarch64.so.1" --inhibit-cache \
            --library-path "$libs:$system_libs:$runtime/system/lib/aarch64-linux-gnu" \
            "$runtime/denial/usr/lib/denial-apps/settings" "$@"
        ;;
    localsend_app)
        bundle=$desktop/opt/localsend_app
        export GDK_GL=${GDK_GL:-gles}
        ;;
    kruftle) bundle=$desktop/usr/lib/kruftle ;;
    *) exit 2 ;;
esac
export LD_LIBRARY_PATH=$bundle/lib:$libs
exec "$bundle/$app" "$@"
