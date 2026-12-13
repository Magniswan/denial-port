#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
export DENIAL_PORT_RUNTIME=$sandbox/runtime DENIAL_PORT_DESKTOP=$sandbox/desktop
export XDG_RUNTIME_DIR=$sandbox/run
export DENIAL_SETTINGS_GPU_DIR=$sandbox/bridge DENIAL_SETTINGS_GPU_LIBS=$sandbox/gpu
export DENIAL_SETTINGS_EGL_CHECK=$sandbox/egl-check
export TEST_TRACE=$sandbox/trace TEST_PROBE_RESULT=0 TEST_GPU_RESULT=0
loader=$DENIAL_PORT_RUNTIME/system/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1
mkdir -p "${loader%/*}" "$XDG_RUNTIME_DIR" "$sandbox/bridge" "$sandbox/gpu"
touch "$sandbox/bridge/libEGL.so.1" "$sandbox/gpu/libwpe-mali-gbm-compat.so" "$sandbox/egl-check"
ln -s "$root/amr/desktop-app.sh" "$sandbox/denial-settings"
cat >"$loader" <<'EOF'
#!/bin/sh
while [ "$#" -gt 0 ]; do
    case "$1" in
        --inhibit-cache) shift ;;
        --preload|--library-path) shift 2 ;;
        *) break ;;
    esac
done
case "$1" in
    */egl-check) echo probe >>"$TEST_TRACE"; exit "$TEST_PROBE_RESULT" ;;
esac
if [ "${LIBGL_ALWAYS_SOFTWARE:-}" = 1 ]; then
    echo software >>"$TEST_TRACE"
else
    [ "$VK_DRIVER_FILES" = /dev/null ] && [ "$VK_ICD_FILENAMES" = /dev/null ] || exit 99
    echo gpu >>"$TEST_TRACE"
    exit "$TEST_GPU_RESULT"
fi
EOF
chmod +x "$loader" "$sandbox/egl-check"
check() {
    : >"$TEST_TRACE"
    "$sandbox/denial-settings"
    diff -u - "$TEST_TRACE"
}
check <<'EOF'
probe
gpu
EOF
grep -q 'gpu=gbm-dmabuf' "$XDG_RUNTIME_DIR/settings-renderer"
TEST_PROBE_RESULT=5 check <<'EOF'
probe
software
EOF
grep -q 'software=lavapipe' "$XDG_RUNTIME_DIR/settings-renderer"
TEST_GPU_RESULT=2 check <<'EOF'
probe
gpu
software
EOF
grep -q 'exited (2)' "$XDG_RUNTIME_DIR/settings-egl-check.log"
: >"$TEST_TRACE"
status=0
TEST_GPU_RESULT=143 "$sandbox/denial-settings" || status=$?
[ "$status" = 143 ]
[ "$(wc -l <"$TEST_TRACE")" -eq 2 ]
unset DENIAL_SETTINGS_GPU_DIR
check <<'EOF'
software
EOF
touch "$sandbox/gpu/libpen-mali-gbm-compat.so"
check <<'EOF'
probe
gpu
EOF
grep -q 'gpu=y02-wayland' "$XDG_RUNTIME_DIR/settings-renderer"
: >"$TEST_TRACE"
status=0
TEST_PROBE_RESULT=5 "$sandbox/denial-settings" || status=$?
[ "$status" = 1 ] && [ "$(cat "$TEST_TRACE")" = probe ] || exit 1
echo 'Settings renderer selection, failed probe, failed app and signal handling passed'
