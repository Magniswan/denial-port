#!/bin/bash
# Exercise the Y02 GTK selection and fallback without a GPU or real app data.
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT
export DENIAL_PORT_RUNTIME=$temp/runtime DENIAL_PORT_DESKTOP=$temp/desktop-apps
export DENIAL_SETTINGS_GPU_LIBS=$temp/gpu DENIAL_SETTINGS_EGL_CHECK=$temp/check
export XDG_RUNTIME_DIR=$temp/run XDG_DATA_HOME=$temp/data XDG_CONFIG_HOME=$temp/config HOME=$temp/home
export TRACE=$temp/trace
mkdir -p "$temp"/{gpu,run,config,home,runtime,desktop-apps/opt}
touch "$temp/gpu/libpen-mali-gbm-compat.so"
cat >"$temp/check" <<'SH'
#!/bin/sh
test "$1" = --gtk && test "$GDK_GL" = gles && test -z "${LD_PRELOAD:-}" || exit 2
exit "$PROBE_STATUS"
SH
chmod +x "$temp/check"
for spec in localsend_app:localsend_app yetease-music:yeteasemusic piliplus:piliplus denial-app-fluffychat:fluffychat; do
    cmd=${spec%:*}
    bundle=$temp/desktop-apps/opt/${spec#*:}
    mkdir -p "$bundle/bin"
    ln -s "$root/amr/desktop-app.sh" "$temp/$cmd"
    ln -s /bin/true "$bundle/bin/start-keyring"
    binary=$bundle/$cmd
    if [ "$cmd" = denial-app-fluffychat ]; then binary=$bundle/fluffychat; fi
    cat >"$binary" <<'SH'
#!/bin/sh
set -eu
test -z "${LD_PRELOAD:-}"
if [ "$PROBE_STATUS" = 0 ]; then
    test "$GDK_GL" = gles
    test "${LD_LIBRARY_PATH%%:*}" = "$DENIAL_SETTINGS_GPU_LIBS"
    test -z "${LIBGL_ALWAYS_SOFTWARE:-}"
else
    test "$FLUTTER_LINUX_RENDERER" = software
fi
if [ "${0##*/}" = piliplus ] && [ ! -c /dev/mpp_service ]; then
    case "$LD_LIBRARY_PATH" in *components/mpv-2/lib:*) ;; *) exit 1 ;; esac
fi
echo "$PROBE_STATUS" >>"$TRACE"
SH
    chmod +x "$binary"
    PROBE_STATUS=0 "$temp/$cmd"
    PROBE_STATUS=1 "$temp/$cmd"
done
test "$(wc -l <"$TRACE")" = 8
echo 'PASS: Y02 four GTK entry points with successful probe and software fallback'
