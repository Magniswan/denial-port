#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
export HOME=$sandbox/home XDG_RUNTIME_DIR=$sandbox/run
export DENIAL_WEB_BUNDLE=$sandbox/release/desktop-apps/opt/epiphany
export DENIAL_SETTINGS_GPU_DIR=$sandbox/bridge DENIAL_SETTINGS_GPU_LIBS=$sandbox/gpu
export DENIAL_SETTINGS_EGL_CHECK=$sandbox/egl-check
export TEST_TRACE=$sandbox/trace TEST_PROBE_RESULT=0
loader=$sandbox/release/runtime/system/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1
mkdir -p "${loader%/*}" "$DENIAL_WEB_BUNDLE" "$XDG_RUNTIME_DIR" "$HOME" \
    "$DENIAL_SETTINGS_GPU_DIR" "$DENIAL_SETTINGS_GPU_LIBS"
touch "$DENIAL_SETTINGS_GPU_DIR/libEGL.so.1" "$DENIAL_SETTINGS_GPU_LIBS/libmali.so.1"
printf '#!/bin/sh\n' >"$DENIAL_SETTINGS_EGL_CHECK"
cat >"$loader" <<'EOF'
#!/bin/sh
set -eu
preload=
while [ "$#" -gt 0 ]; do
    case "$1" in
        --inhibit-cache) shift ;;
        --library-path) shift 2 ;;
        --preload) preload=$2; shift 2 ;;
        *) break ;;
    esac
done
if [ "$1" = "$DENIAL_SETTINGS_EGL_CHECK" ]; then
    test -n "$preload"
    echo probe >>"$TEST_TRACE"
    exit "$TEST_PROBE_RESULT"
fi
if [ "${DENIAL_WEB_RENDERER:-mali}" = mali ]; then
    bridge=$DENIAL_SETTINGS_GPU_DIR
    if [ -r "$DENIAL_WEB_BUNDLE/gtk-egl/libEGL.so.1" ]; then bridge=$DENIAL_WEB_BUNDLE/gtk-egl; fi
    test "$preload" = "$bridge/libEGL.so.1:$DENIAL_SETTINGS_GPU_LIBS/libwpe-mali-gbm-compat.so:$DENIAL_SETTINGS_GPU_LIBS/libmali_hook.so.1:$DENIAL_SETTINGS_GPU_LIBS/libmali.so.1"
    test "$DENIAL_WEB_COMMON_PRELOAD" = "$DENIAL_SETTINGS_GPU_LIBS/libwpe-mali-gbm-compat.so:$DENIAL_SETTINGS_GPU_LIBS/libmali_hook.so.1:$DENIAL_SETTINGS_GPU_LIBS/libmali.so.1"
    test -z "${LIBGL_ALWAYS_SOFTWARE:-}${FLUTTER_LINUX_RENDERER:-}${WEBKIT_DISABLE_COMPOSITING_MODE:-}${WEBKIT_DISABLE_DMABUF_RENDERER:-}${WEBKIT_DMABUF_RENDERER_FORCE_SHM:-}"
    test "$WEBKIT_FORCE_COMPOSITING_MODE" = 1
    case "$DENIAL_WEB_PROCESS_LIBS" in "$DENIAL_WEB_BUNDLE/web-egl:"*) ;; *) exit 90 ;; esac
    case "$DENIAL_WEB_PROCESS_PRELOAD" in "$DENIAL_WEB_BUNDLE/web-egl/libEGL.so.1:"*) ;; *) exit 91 ;; esac
    echo mali >>"$TEST_TRACE"
else
    test -z "$preload"
    test "$LIBGL_ALWAYS_SOFTWARE" = 1
    test "$FLUTTER_LINUX_RENDERER" = software
    test "$WEBKIT_DISABLE_COMPOSITING_MODE" = 1
    test -z "${DENIAL_WEB_PROCESS_PRELOAD:-}"
    echo software >>"$TEST_TRACE"
fi
EOF
chmod +x "$loader" "$DENIAL_SETTINGS_EGL_CHECK"
# A desktop session's old software overrides must be cleared on the GPU path.
export LIBGL_ALWAYS_SOFTWARE=1 FLUTTER_LINUX_RENDERER=software
export WEBKIT_DISABLE_COMPOSITING_MODE=1 WEBKIT_DISABLE_DMABUF_RENDERER=1
export WEBKIT_DMABUF_RENDERER_FORCE_SHM=1
unset DENIAL_WEB_RENDERER
sh "$root/apps/epiphany/start.sh"
printf 'probe\nmali\n' | diff -u - "$TEST_TRACE"
: >"$TEST_TRACE"
mkdir -p "$DENIAL_WEB_BUNDLE/gtk-egl"
touch "$DENIAL_WEB_BUNDLE/gtk-egl/libEGL.so.1" "$DENIAL_WEB_BUNDLE/gtk-egl/libwayland-egl.so.1"
sh "$root/apps/epiphany/start.sh"
printf 'probe\nmali\n' | diff -u - "$TEST_TRACE"
: >"$TEST_TRACE"
if TEST_PROBE_RESULT=1 sh "$root/apps/epiphany/start.sh"; then exit 92; fi
printf 'probe\n' | diff -u - "$TEST_TRACE"
: >"$TEST_TRACE"
mv "$DENIAL_SETTINGS_GPU_LIBS/libmali.so.1" "$sandbox/saved-mali"
if sh "$root/apps/epiphany/start.sh"; then exit 93; fi
test ! -s "$TEST_TRACE"
DENIAL_WEB_RENDERER=software sh "$root/apps/epiphany/start.sh"
printf 'software\n' | diff -u - "$TEST_TRACE"
echo 'PASS: browser GPU default, child EGL paths, failed probe and explicit software mode'
