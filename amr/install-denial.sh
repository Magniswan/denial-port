#!/bin/sh
set -eu
set -o pipefail
umask 077

assets=$1
root=$2
mode=$3
legacy=$4
case "$mode" in install|probe|desktop) ;; *) exit 2 ;; esac
profile_root= compatible= kernel=
while IFS='=' read -r key value || [ -n "$key" ]; do
    case "$key" in
        DENIAL_INSTALL_ROOT) profile_root=$value ;;
        DENIAL_DEVICE_COMPATIBLE) compatible=$value ;;
        DENIAL_KERNEL_RELEASE) kernel=$value ;;
    esac
done <"$assets/install-profile.conf"
test "$root" = "$profile_root"
test -n "$compatible" && test -n "$kernel"
test "$(uname -m)" = aarch64 && test "$(uname -r)" = "$kernel" &&
    tr '\000' '\n' </proc/device-tree/compatible | grep -Fx "$compatible" >/dev/null || {
        echo '当前设备不匹配安装配置，未接管显示'; exit 92;
    }
mkdir -p "$root/releases" "$root/shared"
test "$(cd "$root" && pwd -P)" = "$root"
test ! -L "$root/releases" && test ! -L "$root/shared"
# Explicit directory-development mode keeps the selected installation. The
# repair action validates the selected directory instead of selecting an older
# bundled program over directory-managed updates.
if [ -f "$root/use-installed-release" ]; then
    release=$(readlink -f "$root/current")
    case "$release" in "$root"/releases/*) ;; *) exit 93 ;; esac
    (cd "$release" && sha256sum -c files.sha256 >/dev/null)
    test -x "$release/run-denial.sh" && test -x "$release/display-session"
    echo "DENIAL_DIRECTORY_MODE release=$release"
    if [ "$mode" = install ]; then
        echo '独立目录校验完成，保留当前目录版本'
        exit 0
    fi
    exec /bin/sh "$release/run-denial.sh" "$release" "$root" "$mode"
fi
stage=
cleanup() { if [ -n "$stage" ] && [ -d "$stage" ]; then rm -rf -- "$stage"; fi; }
trap cleanup EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

# Serialize installation even when invoked outside Falcon. launch.lock is held
# by the JSAPI child for the entire desktop session.
exec 8>"$root/install.lock"
flock -n 8 || { echo '另一个安装正在进行'; exit 75; }
echo "DENIAL_INSTALL root=$root"
(cd "$assets" && sha256sum -c payload.sha256)
program_hash=$(awk '$2 == "program.tar.gz" { print $1 }' "$assets/payload.sha256")
runtime_hash=$(awk '$2 == "denial-runtime.tar.gz" { print $1 }' "$assets/payload.sha256")
desktop_hash=$(awk '$2 == "desktop-apps.tar.gz" { print $1 }' "$assets/payload.sha256")
test "${#program_hash}" = 64 && test "${#runtime_hash}" = 64 && test "${#desktop_hash}" = 64

install_archive() {
    archive=$1 hash=$2 name=$3 member=$4
    target=$root/shared/$name-$hash
    if [ ! -f "$target/.installed" ]; then
        test ! -e "$target" || { echo "不完整的安装目录：$target"; exit 1; }
        stage=$(mktemp -d "$root/shared/.install.XXXXXX")
        gzip -dc "$archive" | tar -xf - -C "$stage"
        test -d "$stage/$member"
        printf '%s\n' "$hash" >"$stage/$member/.installed"
        mv "$stage/$member" "$target"
        cleanup
        stage=
    fi
}
install_archive "$assets/denial-runtime.tar.gz" "$runtime_hash" runtime runtime
runtime=$target
install_archive "$assets/desktop-apps.tar.gz" "$desktop_hash" desktop desktop-apps
desktop=$target

release=$root/releases/$program_hash
if [ ! -f "$release/.installed" ]; then
    test ! -e "$release" || { echo '程序目录不完整'; exit 1; }
    stage=$(mktemp -d "$root/releases/.install.XXXXXX")
    gzip -dc "$assets/program.tar.gz" | tar -xf - -C "$stage"
    (cd "$stage" && sha256sum -c files.sha256)
    test -x "$stage/display-session" && test -x "$stage/aot-check"
    ln -s "$runtime" "$stage/runtime"
    ln -s "$desktop" "$stage/desktop-apps"
    printf '%s\n' "$program_hash" >"$stage/.installed"
    mv "$stage" "$release"
    stage=
fi
(cd "$release" && sha256sum -c files.sha256 >/dev/null)
test "$(readlink "$release/runtime")" = "$runtime"
test "$(readlink "$release/desktop-apps")" = "$desktop"

# Copy once, without deleting or moving the user's old installation. Complete
# each directory in a staging area before making it visible at its new path.
if [ ! -f "$root/.migration-complete" ]; then
    for name in config data .local hardware.conf; do
        if [ -e "$legacy/$name" ] && [ ! -e "$root/$name" ]; then
            stage=$(mktemp -d "$root/.migration.XXXXXX")
            cp -a "$legacy/$name" "$stage/item"
            mv "$stage/item" "$root/$name"
            cleanup
            stage=
        fi
    done
    # Rebind the generated font link; user font directories are preserved.
    if [ -L "$root/data/fonts" ]; then
        # busybox 的 ln 在目标是目录软链时会跟进去，先删再建才幂等
        rm -f "$root/data/fonts"
        ln -s "$root/current/runtime/share/fonts" "$root/data/fonts"
    fi
    : >"$root/.migration-complete"
fi

# Proprietary GPU libraries stay device supplied. Copy the verified local
# runtime once, so uninstalling another AMR cannot break this desktop.
if [ ! -d "$root/gpu-runtime" ]; then
    for candidate in "$legacy/gpu-runtime" \
        /userdisk/secondary/miniapp/data/mini_app/pkg/8001779591038450/[ab]/assets/wpe-runtime; do
        [ -r "$candidate/runtime/gpu-runtime.sh" ] || continue
        (cd "$candidate" && sha256sum -c "$release/flutter-gpu.sha256" >/dev/null 2>&1) || continue
        stage=$(mktemp -d "$root/.gpu.XXXXXX")
        cp -a "$candidate/." "$stage/"
        mv "$stage" "$root/gpu-runtime"
        stage=
        break
    done
fi
test -d "$root/gpu-runtime" || { echo '缺少此设备已验证的 Mali 依赖'; exit 1; }
(cd "$root/gpu-runtime" && sha256sum -c "$release/flutter-gpu.sha256")

# Validate the actual root isolate with the installed engine before selecting
# this release or releasing Falcon's display. ELF architecture alone is not
# enough: Android and Linux ARM64 snapshots have different VM configurations.
libs=$runtime/system/usr/lib/aarch64-linux-gnu
bundle=$runtime/denial/usr/lib/denial/flutter
timeout -k 2 45 "$libs/ld-linux-aarch64.so.1" --inhibit-cache \
    --library-path "$libs:$runtime/system/lib/aarch64-linux-gnu" "$release/aot-check" \
    "$bundle/lib/libflutter_engine.so" "$release/denial-shell-aot.so" \
    "$bundle/data/flutter_assets" "$bundle/data/icudtl.dat"
ln -s "$release" "$root/.current-$$"
mv -Tf "$root/.current-$$" "$root/current"
printf 'DENIAL_INSTALL_READY release=%s\n' "$release"
flock -u 8
exec 8>&-
if [ "$mode" = install ]; then
    echo '独立目录安装和兼容检查完成'
    exit 0
fi
exec /bin/sh "$release/run-denial.sh" "$release" "$root" "$mode"
