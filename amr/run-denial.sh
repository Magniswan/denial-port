#!/bin/sh
set -eu
set -o pipefail
umask 077

assets=$1
. "$assets/device-profile.sh"
pen_matches || { echo '设备或固件与桌面不匹配'; exit 92; }
state=$2
mode=$3
runtime=$assets/runtime
if [ "$mode" = session ]; then
    . "$assets/diagnostic-runtime.sh"
fi

test "$(uname -m)" = aarch64 || { echo 'Denial 需要 ARM64'; exit 1; }

test -x "$runtime/tools/engine-check" || { echo '请先完成独立目录安装'; exit 1; }

system=$runtime/system
libs=$system/usr/lib/aarch64-linux-gnu
loader=$libs/ld-linux-aarch64.so.1
library_path=$libs:$system/lib/aarch64-linux-gnu
bundle=$runtime/denial/usr/lib/denial/flutter
denial=$runtime/denial/usr/bin/deniald
if [ -f "$assets/deniald" ]; then
    chmod 700 "$assets/deniald"
    denial=$assets/deniald
fi
export LD_LIBRARY_PATH=
unset LD_PRELOAD LD_AUDIT

probe() {
    "$loader" --inhibit-cache --library-path "$library_path" "$denial" --version
    "$loader" --inhibit-cache --library-path "$library_path" \
        "$runtime/tools/engine-check" "$bundle/lib/libflutter_engine.so"
    echo 'Denial ARM64 运行环境检查通过'
}
if [ "$mode" = probe ]; then
    probe
    exit 0
fi

# Optional local hardware overrides. Read values as data, never as shell code.
if [ -r "$state/hardware.conf" ]; then
    while IFS='=' read -r key value || [ -n "$key" ]; do
        case "$key" in
            DENIAL_FIRMWARE_PROFILE|DENIAL_DRM_CONNECTOR|DENIAL_TOUCH_DEVICE|DENIAL_TOUCH_CALIBRATION|DENIAL_PANEL_SCALE|DENIAL_PANEL_ORIENTATION|DENIAL_ALSA_PLAYBACK_PCM|DENIAL_GPU_RUNTIME_DIR|DENIAL_HOME_DEVICE|DENIAL_POWER_DEVICE|DENIAL_BACKLIGHT|DENIAL_SETTINGS_MALI_DIR|DENIAL_PERSIST_DIR|DENIAL_WIFI_INTERFACE|DENIAL_WPA_CONTROL_DIR|DENIAL_TOP_DASHBOARD|DENIAL_USE_STOCK_SHELL|DENIAL_SENSOR_AXIS_DATA|DENIAL_SENSOR_AXES|DENIAL_ON_DEMAND_KEYBOARD)
                export "$key=$value"
                ;;
        esac
    done <"$state/hardware.conf"
fi

card=
for connector in /sys/class/drm/card[0-9]*-*/status; do
    [ -r "$connector" ] || continue
    read -r status < "$connector"
    [ "$status" = connected ] || continue
    node=${connector%/*}
    node=${node##*/}
    if [ -n "${DENIAL_DRM_CONNECTOR:-}" ] && [ "$node" != "$DENIAL_DRM_CONNECTOR" ]; then
        continue
    fi
    node=/dev/dri/${node%%-*}
    [ -c "$node" ] || continue
    if [ -n "$card" ] && [ "$card" != "$node" ]; then
        echo '检测到多个显示设备，无法自动选择'
        exit 1
    fi
    card=$node
    selected_connector=$connector
done
if [ -z "$card" ]; then
    echo '未检测到已连接的 DRM 显示设备'
    exit 1
fi

persist=${DENIAL_PERSIST_DIR:-$state}
case "$persist" in
    /*) ;;
    *) echo 'DENIAL_PERSIST_DIR requires an absolute device path'; exit 1 ;;
esac
mkdir -p "$persist"
persist=$(cd "$persist" && pwd -P)

if [ "$mode" = desktop ]; then
    echo 'DENIAL_STAGE stage=runtime_probe'
    probe
    # The firmware system bus reloads its configuration in the original
    # mount namespace. Start UPower before display-session isolates fonts.
    upower=$assets/services/upower-service.sh
    [ -x "$upower" ] || upower=$persist/services/upower-service.sh
    if [ "$pen_upower" = 1 ] && [ -x "$upower" ]; then
        DENIAL_UPOWER_STATE="$persist/services/upower-state" "$upower" start ||
            echo 'UPower 电池服务启动失败，请检查服务日志' >&2
    fi
    echo 'DENIAL_STAGE stage=display_supervisor'
    exec "$assets/display-session" /bin/sh "$assets/run-denial.sh" "$assets" "$state" session
fi
test "$mode" = session
test -n "$DENIAL_SESSION_READY" && test -n "$DENIAL_SESSION_RELEASED"
if [ "${DENIAL_PRIVATE_FONT_MOUNTS:-0}" = 1 ]; then
    sh "$assets/session-fonts.sh" "$runtime/share/fonts" || echo 'DENIAL_FONTS standard font directory unavailable' >&2
fi

firmware_profile=${DENIAL_FIRMWARE_PROFILE:-/etc/miniapp/resources/cfg.json}
connector_dir=${selected_connector%/*}
connector_id=${connector_dir##*/}
output=${connector_id#*-}
native_mode=$(head -n 1 "$connector_dir/modes")
native_width=${native_mode%x*}
native_height=${native_mode#*x}
# The controller mode provides timing. A panel profile describes the visible area.
if [ -x "$assets/deniald" ] && [ -r "$firmware_profile" ]; then
    if awk -v mode_width="$native_width" -v mode_height="$native_height" \
        -v orientation="${DENIAL_PANEL_ORIENTATION:-portrait}" \
        -f "$assets/panel-profile.awk" "$firmware_profile" >"$state/panel-profile"; then
        IFS=, read -r panel_x panel_y panel_width panel_height panel_rotation <"$state/panel-profile"
        export DENIAL_OUTPUT_VIEWPORT=$output,$panel_x,$panel_y,$panel_width,$panel_height
        DENIAL_TOUCH_CALIBRATION=${DENIAL_TOUCH_CALIBRATION:-$(sed -n '2p' "$state/panel-profile")}
        panel_transform=$panel_rotation
        [ "$panel_rotation" != 0 ] || panel_transform=normal
        printf 'transform=%s,%s\nscale=%s,%s\n' "$output" "$panel_transform" "$output" \
            "${DENIAL_PANEL_SCALE:-1}" >"$state/panel-output.conf"
        output_config=$state/panel-output.conf
        echo "DENIAL_PANEL mode=$native_mode viewport=$DENIAL_OUTPUT_VIEWPORT rotation=$panel_rotation orientation=${DENIAL_PANEL_ORIENTATION:-portrait}"
    else
        echo "DENIAL_PANEL using the full DRM mode $native_mode"
    fi
fi

for directory in config data .local/state; do
    if [ "$persist" != "$state" ] && [ -d "$state/$directory" ] && [ ! -e "$persist/$directory" ]; then
        mkdir -p "$(dirname "$persist/$directory")"
        stage=$(mktemp -d "$persist/.migration.XXXXXX")
        if cp -a "$state/$directory/." "$stage/" && mv -T -n "$stage" "$persist/$directory"; then
            if [ -d "$stage" ]; then rm -rf -- "$stage"; fi
        else
            rm -rf -- "$stage"
            exit 1
        fi
    fi
done
export HOME=$persist
export XDG_CONFIG_HOME=$persist/config
export XDG_CACHE_HOME=$state/cache
export XDG_DATA_HOME=$persist/data
export XDG_STATE_HOME=$persist/.local/state
export XDG_RUNTIME_DIR=$state/run
mkdir -p "$XDG_CONFIG_HOME" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_RUNTIME_DIR"
chmod 700 "$XDG_RUNTIME_DIR"
echo "DENIAL_STORAGE config=$XDG_CONFIG_HOME data=$XDG_DATA_HOME"
if [ "${DENIAL_USE_STOCK_SHELL:-0}" != 1 ] && [ -s "$assets/denial-shell-aot.so" ]; then
    patched=$XDG_RUNTIME_DIR/denial-pen-shell
    mkdir -p "$patched/lib"
    if [ -s "$assets/shell-fonts/MaterialIcons-Regular.otf" ]; then
        # Keep shared runtime assets intact; only this shell's icon font is
        # expanded to contain the new keyboard controls.
        [ ! -L "$patched/data" ] || rm -f "$patched/data"
        mkdir -p "$patched/data/flutter_assets/fonts"
        for entry in "$bundle/data"/*; do
            [ "${entry##*/}" = flutter_assets ] || ln -sfn "$entry" "$patched/data/${entry##*/}"
        done
        for entry in "$bundle/data/flutter_assets"/*; do
            [ "${entry##*/}" = fonts ] || ln -sfn "$entry" "$patched/data/flutter_assets/${entry##*/}"
        done
        for entry in "$bundle/data/flutter_assets/fonts"/*; do
            ln -sfn "$entry" "$patched/data/flutter_assets/fonts/${entry##*/}"
        done
        ln -sfn "$assets/shell-fonts/MaterialIcons-Regular.otf" "$patched/data/flutter_assets/fonts/MaterialIcons-Regular.otf"
    else
        ln -sfn "$bundle/data" "$patched/data"
    fi
    ln -sf "$bundle/lib/libflutter_engine.so" "$patched/lib/libflutter_engine.so"
    ln -sf "$assets/denial-shell-aot.so" "$patched/lib/libapp.so"
    bundle=$patched
fi
export DENIAL_COMPOSITOR_BINARY=$assets/denial-command.sh
export DENIAL_PORT_COMPOSITOR=$denial DENIAL_PORT_LOADER=$loader DENIAL_PORT_LIBRARY_PATH=$library_path
unset DENIAL_PEN_SYSTEM_HELPER
if [ "${pen_systemPower:-0}" = 1 ]; then export DENIAL_PEN_SYSTEM_HELPER=$assets/pen-system.sh; fi
chmod 700 "$DENIAL_COMPOSITOR_BINARY"
# The launcher resolves current before starting us. Keep persistent font links
# usable when a later update or app change prunes that physical release.
font_link=$XDG_DATA_HOME/fonts
font_target=$runtime/share/fonts
if [ "$(readlink -f "$state/current" 2>/dev/null || :)" = "$assets" ]; then
    font_target=$state/current/runtime/share/fonts
fi
if [ -L "$font_link" ]; then
    # A dangling symlink fails -e but still occupies the name. Only migrate
    # links created by older Denial releases, leaving custom links untouched.
    case "$(readlink "$font_link")" in
        "$state"/releases/*/runtime/share/fonts) ln -sfn "$font_target" "$font_link" ;;
    esac
elif [ ! -e "$font_link" ]; then
    ln -s "$font_target" "$font_link"
fi
export XKB_CONFIG_ROOT=$system/usr/share/X11/xkb
export FONTCONFIG_FILE=$assets/fonts.conf
export LIBGL_DRIVERS_PATH=$libs/dri
export __EGL_VENDOR_LIBRARY_FILENAMES=$system/usr/share/glvnd/egl_vendor.d/50_mesa.json
export DENIAL_NO_VULKAN=1
export NO_COLOR=1
export DENIAL_GL_DIAGNOSTICS_DIR=$state
export LIBSEAT_BACKEND=${LIBSEAT_BACKEND:-builtin}
export SEATD_VTBOUND=0
unset DISPLAY WAYLAND_DISPLAY

if [ "$pen_gpu" = y02 ]; then
    . "$assets/y02-gpu.sh"
else
    # Online releases carry a profile-matched driver. Older directory installs retain their local GPU runtime.
    DIR=
    for installed in "${DENIAL_GPU_RUNTIME_DIR:-$assets/gpu-runtime}" "$state/gpu-runtime"; do
        [ -r "$installed/runtime/gpu-runtime.sh" ] || continue
        if (cd "$installed" && sha256sum -c "$assets/flutter-gpu.sha256" >/dev/null 2>&1); then
            DIR=$installed
            break
        fi
    done
    if [ -z "$DIR" ]; then
        echo 'Mali 驱动校验失败，请在 Denial 启动器中选择「下载 / 更新」'
        exit 1
    fi
    VAR_DIR=$state
    DRM=$card
    WPE_GPU_MODE=required
    WPE_GPU_MODE_FILE=/dev/null
    WPE_FORCE_FULL_REPAINT_OVERRIDE_SET=0
    . "$DIR/runtime/gpu-runtime.sh"
    gpu_runtime_init
fi
. "$assets/touch-runtime.sh"
. "$assets/desktop-runtime.sh"
. "$assets/audio-runtime.sh"
. "$assets/bluetooth-runtime.sh"
. "$assets/pipewire-runtime.sh"
cpu_policy=/sys/devices/system/cpu/cpufreq/policy0
restore_performance=0
cleanup_session() {
    if [ "$restore_performance" = 1 ] && [ "$(cat "$cpu_policy/scaling_governor")" = ondemand ]; then
        echo performance >"$cpu_policy/scaling_governor" || :
    fi
    if [ -n "${sensor_report_original:-}" ]; then
        printf '%s\n' "$sensor_report_original" >/sys/kernel/gsensor/report_active || :
    fi
    stop_audio
    stop_pipewire
    restore_bluetooth "${bluetooth_journal:-}"
    stop_session_bus
    cleanup_gpu_modules
    cleanup_touch
}
touch_owned=0
diagnostic_stage gpu_probe
if ! probe_gpu; then
    echo 'Mali GPU 检查未通过，无法启动 Denial'
    exit 1
fi
diagnostic_stage touch_setup
setup_touch
export DENIAL_MOBILE_DEFAULT_FULLSCREEN=${DENIAL_MOBILE_DEFAULT_FULLSCREEN:-1}
export DENIAL_RESIZE_ON_SCREEN_KEYBOARD=${DENIAL_RESIZE_ON_SCREEN_KEYBOARD:-1}
if welcome_window_exceeds_output "${panel_width:-$native_width}" "${panel_height:-$native_height}" \
    "${panel_rotation:-0}" "${DENIAL_PANEL_SCALE:-1}"; then
    export DENIAL_DEFER_WELCOME=1
    export DENIAL_FIT_INITIAL_WINDOWS=1
    export DENIAL_ON_DEMAND_KEYBOARD=${DENIAL_ON_DEMAND_KEYBOARD:-1}
    DENIAL_TOP_DASHBOARD=${DENIAL_TOP_DASHBOARD:-1}
fi
if [ "${DENIAL_TOP_DASHBOARD:-0}" = 1 ]; then
    export DENIAL_TOP_DASHBOARD
else
    unset DENIAL_TOP_DASHBOARD
fi
diagnostic_stage desktop_setup
setup_desktop_apps
unset LD_LIBRARY_PATH LD_PRELOAD LIBGL_DRIVERS_PATH __EGL_VENDOR_LIBRARY_FILENAMES LIBGL_ALWAYS_SOFTWARE
if [ "$pen_gpu" = y02 ]; then
    unset GALLIUM_DRIVER MESA_LOADER_DRIVER_OVERRIDE GBM_ALWAYS_SOFTWARE GBM_BACKEND
    library_path=$MALI_LIB:$library_path
    preload=$GPU_SHIM
    # Check the actual compositor before the stock UI releases DRM master.
    # No Flutter bundle and a zero duration select Denial's TEST_ONLY path.
    diagnostic_stage y02_renderer
    if ! (
        unset DENIAL_OUTPUT_VIEWPORT
        export RUST_LOG=info
        timeout -k 2 8 "$loader" --inhibit-cache --preload "$preload" --library-path "$library_path" \
            "$denial" --device "$card" --commit-seconds 0 --no-xwayland --no-polkit-agent
    ) >"$XDG_RUNTIME_DIR/y02-renderer.log" 2>&1 ||
        ! grep -Fq 'GL Renderer: "Mali-G52"' "$XDG_RUNTIME_DIR/y02-renderer.log" ||
        ! grep -Fq 'atomic TEST_ONLY accepted' "$XDG_RUNTIME_DIR/y02-renderer.log"; then
        echo 'Y02 Mali-G52 硬件渲染检查失败'
        exit 1
    fi
    echo 'DENIAL_RENDERER Mali-G52 TEST_ONLY accepted'
else
    library_path=$assets/mali:$MALI_LIB:$library_path
    preload=$assets/mali/libEGL.so.1:$GPU_SHIM:$DIR/flutter/lib/libmali_egl_getdisplay_compat.so
fi

diagnostic_stage firmware_handoff
: >"$DENIAL_SESSION_READY"
while [ ! -f "$DENIAL_SESSION_RELEASED" ]; do sleep 0.1; done

clients=/sys/kernel/debug/dri/${card##*/card}/clients
waited=0
while [ -r "$clients" ] && awk '$4 == "y" { found = 1 } END { exit !found }' "$clients"; do
    if [ "$waited" -ge 30 ]; then
        echo 'DRM master 未释放，正在恢复词典笔界面'
        exit 1
    fi
    sleep 0.1
    waited=$((waited + 1))
done

# Validate an atomic commit without changing scanout before opening the desktop.
diagnostic_stage drm_commit
if [ "$pen_gpu" = orange ] && [ -z "${DENIAL_OUTPUT_VIEWPORT:-}" ]; then
    if ! timeout --foreground -k 2 8 "$loader" --inhibit-cache --preload "$preload" --library-path "$library_path" \
        "$denial" --device "$card" --commit-seconds 0 --no-xwayland --no-polkit-agent; then
        echo 'DRM 原子提交检查失败，正在恢复词典笔界面'
        exit 1
    fi
fi
set --
if [ -n "${output_config:-}" ]; then
    set -- --output-config "$output_config"
fi
diagnostic_stage session_bus
start_session_bus
diagnostic_stage bluetooth_setup
bluetooth_journal=${DENIAL_SESSION_RELEASED%/*}/bluetooth
prepare_bluetooth "$bluetooth_journal"
diagnostic_stage audio_setup
if [ -x "$assets/bluetooth-audio/bin/pipewire" ]; then
    suspend_stock_bluetooth_audio "$bluetooth_journal.bluealsa" ||
        echo 'DENIAL_AUDIO stock Bluetooth audio left as is' >&2
    start_pipewire || echo 'DENIAL_AUDIO PipeWire unavailable; desktop starts without it' >&2
else
    start_audio
fi
# 设置 / 触屏改音量只动 PipeWire sink，后台把硬件音量同步成同一值
if [ -x "$assets/pen-system-volume.sh" ]; then
    "$assets/pen-system-volume.sh" watch >/dev/null 2>&1 &
    volume_watch=$!
fi
activate_bluetooth "$bluetooth_journal"
if [ "$pen_ondemand" = 1 ] &&
    [ -w "$cpu_policy/scaling_governor" ] &&
    [ "$(cat "$cpu_policy/scaling_governor")" = performance ] &&
    grep -qw ondemand "$cpu_policy/scaling_available_governors"; then
    if echo ondemand >"$cpu_policy/scaling_governor"; then
        restore_performance=1
    fi
fi
# This optional Buildroot ABI was verified on Orange. Other profiles continue
# to use the normal system sensor service. Preserve the firmware's report state.
if [ "$pen_sensorSysfs" = 1 ] && [ -z "${DENIAL_SENSOR_AXIS_DATA:-}" ] && [ -r /sys/kernel/gsensor/axis_data ] &&
    [ -w /sys/kernel/gsensor/report_active ]; then
    sensor_report_original=$(cat /sys/kernel/gsensor/report_active)
    case "$sensor_report_original" in
        0|1)
            printf '1\n' >/sys/kernel/gsensor/report_active
            export DENIAL_SENSOR_AXIS_DATA=/sys/kernel/gsensor/axis_data
            ;;
        *) sensor_report_original= ;;
    esac
fi
diagnostic_stage compositor
diagnostic_watch
compositor_status=0
"$loader" --inhibit-cache --preload "$preload" --library-path "$library_path" \
    "$denial" --device "$card" --wayland --no-xwayland --no-polkit-agent \
    --flutter-bundle "$bundle" "$@" || compositor_status=$?
# 会话内只调了桌面音量，退出时把最终值写回固件，原厂应用才能延续
[ -n "${volume_watch:-}" ] && kill "$volume_watch" 2>/dev/null || :
"$assets/pen-system-volume.sh" sync-firmware >/dev/null 2>&1 || :
exit "$compositor_status"
