#!/bin/sh
# Only use the immutable GPU part belonging to this Denial release.
y02_owned=
y02_module_matches() {
    # Read the NUL-delimited .modinfo field even on firmware without modinfo.
    # Consume the full stream so pipefail cannot turn a grep hit into SIGPIPE.
    LC_ALL=C tr '\000' '\n' < "$1" |
        LC_ALL=C grep -Fx "vermagic=$pen_kernel SMP mod_unload $pen_arch" >/dev/null
}

y02_validate() {
    [ "$pen_gpu" = y02 ] && pen_matches || return 1
    y02_root=$assets/gpu-y02
    [ "$(readlink -f "$y02_root")" = "$y02_root" ] || return 1
    [ -z "$(find "$y02_root" -type l -print)" ] || return 1
    (cd "$y02_root" && sha256sum -c "$assets/y02-gpu.sha256" >/dev/null) || return 1
    for y02_module in pen_system_heap pen_gpu_power pen_gpu_platform bifrost_kbase; do
        y02_module_matches "$y02_root/modules/$pen_kernel/$y02_module.ko" || {
            echo "Y02 驱动与内核版本不匹配：$y02_module" >&2
            return 1
        }
    done
    MALI_LIB=$y02_root/mali/lib
    GPU_SHIM=$MALI_LIB/libpen-mali-gbm-compat.so
}

y02_load() {
    y02_name=$1
    shift
    insmod "$y02_root/modules/$pen_kernel/$y02_name.ko" "$@" || {
        echo "Y02 驱动加载失败：$y02_name ($(uname -v))" >&2
        return 1
    }
    y02_owned="$y02_name $y02_owned"
    echo "DENIAL_Y02 loaded=$y02_name"
}

cleanup_gpu_modules() {
    for y02_module in $y02_owned; do
        y02_wait=0
        while ! rmmod "$y02_module" 2>/dev/null; do
            y02_wait=$((y02_wait + 1))
            if [ "$y02_wait" -ge 20 ]; then
                echo "DENIAL_Y02 busy=$y02_module retaining dependencies" >&2
                return 1
            fi
            sleep 0.1
        done
        echo "DENIAL_Y02 unloaded=$y02_module"
    done
    y02_owned=
}

probe_gpu() {
    y02_validate || { echo 'Y02 固件或独立 GPU 分包校验失败'; return 1; }
    if [ "$(id -u)" != 0 ] || ! command -v insmod >/dev/null 2>&1 ||
        [ "$(cat /proc/sys/kernel/modules_disabled 2>/dev/null)" = 1 ]; then
        echo 'Y02 当前系统不允许加载 GPU 驱动' >&2
        return 1
    fi
    # Leave another session's modules, heap and platform binding untouched.
    for y02_module in pen_system_heap pen_gpu_power pen_gpu_platform bifrost_kbase; do
        [ ! -d "/sys/module/$y02_module" ] || return 1
    done
    [ ! -e /dev/mali0 ] && [ ! -e /dev/dma_heap/system ] &&
        [ ! -L /sys/bus/platform/devices/ff320000.gpu/driver ] || return 1
    y02_trial=$(od -An -N8 -tx1 /dev/urandom | tr -d ' \n')
    [ "$(printf %s "$y02_trial" | wc -c)" -eq 16 ] || return 1
    y02_load pen_system_heap || return 1
    y02_load pen_gpu_power || return 1
    y02_load pen_gpu_platform admit_enabled=1 trial="$y02_trial" || return 1
    [ "$(cat /sys/bus/platform/devices/ff320000.gpu/driver_override)" = "pen-gpu-hold-$y02_trial" ] || return 1
    y02_load bifrost_kbase pen_platform_trial="$y02_trial" || return 1
    for y02_wait in 1 2 3 4 5; do
        if [ -c /dev/mali0 ] && [ -c /dev/dma_heap/system ]; then return 0; fi
        sleep 0.2
    done
    return 1
}
