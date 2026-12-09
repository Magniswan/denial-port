#!/bin/sh
set -eu
umask 077
bundle=$DENIAL_WEB_BUNDLE
desktop=${bundle%/opt/epiphany}
release=${desktop%/*}
runtime=$release/runtime
system=$runtime/system/usr/lib/aarch64-linux-gnu
native=$desktop/usr/lib/aarch64-linux-gnu
webkit=$release/components/webkitgtk-4.1
export DENIAL_WEB_LOADER=$system/ld-linux-aarch64.so.1
export DENIAL_WEB_PROCESSES=$webkit/webkit2gtk-4.1
export DENIAL_WEB_MIGRATOR=$bundle/helpers/ephy-profile-migrator
export DENIAL_WEB_EXTENSIONS=$bundle/web-extensions
export DENIAL_WEB_LOCALE=$bundle/share/locale
export WEBKIT_INJECTED_BUNDLE_PATH=$DENIAL_WEB_PROCESSES/injected-bundle
if [ ! -x /usr/bin/bwrap ] || [ ! -x /usr/bin/xdg-dbus-proxy ]; then
    export WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1
fi
unset LD_LIBRARY_PATH LD_PRELOAD DENIAL_WEB_PROCESS_LIBS DENIAL_WEB_PROCESS_PRELOAD DENIAL_WEB_COMMON_PRELOAD
libs=$bundle/lib:$desktop/lib/aarch64-linux-gnu:$native:$webkit/lib:$release/components/linux-arm64-libs/lib:$system:$runtime/system/lib/aarch64-linux-gnu
export DENIAL_WEB_LIBS=$libs
export GDK_BACKEND=wayland GTK_USE_PORTAL=0
export XDG_DATA_DIRS=$bundle/share:$desktop/usr/share:$runtime/denial/usr/share:${XDG_DATA_DIRS:-/usr/local/share:/usr/share}
export XKB_CONFIG_ROOT=$runtime/system/usr/share/X11/xkb XLOCALEDIR=$desktop/usr/share/X11/locale
export GSETTINGS_SCHEMA_DIR=$bundle/share/glib-2.0/schemas
export GIO_MODULE_DIR=$bundle/gio GIO_USE_TLS=gnutls
export GSETTINGS_BACKEND=keyfile
export GST_PLUGIN_SYSTEM_PATH_1_0=$bundle/gstreamer GST_REGISTRY_FORK=no
export GST_REGISTRY_1_0=${XDG_CACHE_HOME:-$HOME/.cache}/epiphany/gstreamer-registry.bin
export SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt
mkdir -p "${GST_REGISTRY_1_0%/*}" "$HOME/Downloads"
if [ -r "$XDG_RUNTIME_DIR/denial-fonts.conf" ]; then export FONTCONFIG_FILE=$XDG_RUNTIME_DIR/denial-fonts.conf; fi
if [ -r "$XDG_RUNTIME_DIR/denial-pixbuf-loaders.cache" ]; then
    export GDK_PIXBUF_MODULE_FILE=$XDG_RUNTIME_DIR/denial-pixbuf-loaders.cache
fi
case ${LANG:-C} in C|C.*|POSIX) export LANG=zh_CN.UTF-8 LANGUAGE=zh_CN ;; esac
query=$native/libgtk-3-0/gtk-query-immodules-3.0
module=$native/gtk-3.0/3.0.0/immodules/im-wayland.so
if [ -x "$query" ] && [ -r "$module" ]; then
    cache=$(mktemp "$XDG_RUNTIME_DIR/epiphany-im.XXXXXX")
    if "$DENIAL_WEB_LOADER" --library-path "$libs" "$query" "$module" >"$cache"; then
        mv "$cache" "$XDG_RUNTIME_DIR/epiphany-im.cache"
        export GTK_IM_MODULE_FILE=$XDG_RUNTIME_DIR/epiphany-im.cache GTK_IM_MODULE=wayland
    else
        rm -f "$cache"
    fi
fi
bridge=${DENIAL_SETTINGS_GPU_DIR:-}
if [ -r "$bundle/gtk-egl/libEGL.so.1" ]; then bridge=$bundle/gtk-egl; fi
gpu=${DENIAL_SETTINGS_GPU_LIBS:-}
probe=${DENIAL_SETTINGS_EGL_CHECK:-}
case ${DENIAL_WEB_RENDERER:-mali} in
mali)
    if [ ! -x "$probe" ] || [ ! -r "$bridge/libEGL.so.1" ] || [ ! -r "$gpu/libmali.so.1" ]; then
        echo 'DENIAL_WEB Mali GPU runtime unavailable' >&2
        exit 1
    fi
    unset LIBGL_ALWAYS_SOFTWARE __EGL_VENDOR_LIBRARY_FILENAMES FLUTTER_LINUX_RENDERER
    unset WEBKIT_DISABLE_COMPOSITING_MODE WEBKIT_DISABLE_DMABUF_RENDERER WEBKIT_DMABUF_RENDERER_FORCE_SHM
    export GDK_GL=gles WEBKIT_FORCE_COMPOSITING_MODE=1
    vendor=$gpu/libwpe-mali-gbm-compat.so:$gpu/libmali_hook.so.1:$gpu/libmali.so.1
    # Network/profile helper processes also link WebKit's modern GBM symbols.
    # They need the compatibility provider, without the renderer's EGL override.
    export DENIAL_WEB_COMMON_PRELOAD=$vendor
    preload=$bridge/libEGL.so.1:$vendor
    export DENIAL_WEB_LIBS=$bridge:$gpu:$libs
    if ! timeout -k 1 5 "$DENIAL_WEB_LOADER" --inhibit-cache --library-path "$DENIAL_WEB_LIBS" \
        --preload "$preload" "$probe" --gtk >"$XDG_RUNTIME_DIR/epiphany-egl.log" 2>&1; then
        echo 'DENIAL_WEB Mali Wayland EGL check failed (epiphany-egl.log)' >&2
        exit 1
    fi
    export DENIAL_WEB_PROCESS_LIBS=$bundle/web-egl:$gpu:$libs
    export DENIAL_WEB_PROCESS_PRELOAD=$bundle/web-egl/libEGL.so.1:$vendor
    echo 'DENIAL_WEB compositor=mali-requested'
    exec "$DENIAL_WEB_LOADER" --inhibit-cache --library-path "$DENIAL_WEB_LIBS" \
        --preload "$preload" "$bundle/bin/epiphany" "$@"
    ;;
software) ;;
*) echo 'Invalid DENIAL_WEB_RENDERER' >&2; exit 2 ;;
esac
export FLUTTER_LINUX_RENDERER=software LIBGL_ALWAYS_SOFTWARE=1 LP_NUM_THREADS=${DENIAL_SOFTWARE_RENDER_THREADS:-2}
export WEBKIT_DISABLE_DMABUF_RENDERER=1 WEBKIT_DISABLE_COMPOSITING_MODE=1
export LIBGL_DRIVERS_PATH=$native/dri:$system/dri
if [ -r "$XDG_RUNTIME_DIR/denial-mesa-egl.json" ]; then
    export __EGL_VENDOR_LIBRARY_FILENAMES=$XDG_RUNTIME_DIR/denial-mesa-egl.json
fi
echo 'DENIAL_WEB selected=software'
exec "$DENIAL_WEB_LOADER" --inhibit-cache --library-path "$libs" "$bundle/bin/epiphany" "$@"
