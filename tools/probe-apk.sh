#!/bin/sh
# Read-only prerequisites inventory; never loads drivers or alters the firmware.
printf 'kernel='; uname -r
printf 'machine='; uname -m
printf 'os='; sed -n 's/^PRETTY_NAME=//p' /etc/os-release
for node in /dev/binder /dev/hwbinder /dev/vndbinder /dev/binderfs/binder /dev/ashmem; do
    if [ -c "$node" ]; then printf 'device=%s\n' "$node"; fi
done
for namespace in mnt pid net ipc uts user cgroup; do
    if [ -e "/proc/self/ns/$namespace" ]; then printf 'namespace.%s=yes\n' "$namespace"
    else printf 'namespace.%s=no\n' "$namespace"; fi
done
for fs in binder cgroup cgroup2; do
    if grep -qw "$fs" /proc/filesystems; then printf 'filesystem.%s=yes\n' "$fs"
    else printf 'filesystem.%s=no\n' "$fs"; fi
done
for tool in droidloomctl waydroid lxc-start app_process dalvikvm; do
    if command -v "$tool" >/dev/null 2>&1; then printf 'runtime.%s=yes\n' "$tool"
    else printf 'runtime.%s=no\n' "$tool"; fi
done
printf 'init='; cat /proc/1/comm
printf 'memory_kib='; awk '/^MemTotal:/ {print $2}' /proc/meminfo
printf 'storage='; df -Pk /userdisk | tail -n 1
for node in /sys/class/drm/renderD*/device/driver; do
    [ -e "$node" ] || continue
    printf 'render.driver=%s\n' "$(readlink -f "$node")"
done
