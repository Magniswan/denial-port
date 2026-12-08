#!/bin/sh
# Build the single GTK plugin against LocalSend 1.19.0's shipped engine.
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
bundle=$1
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
archive=${LOCALSEND_WINDOW_SOURCE:-$root/build/localsend-window-manager.tgz}
if [ ! -f "$archive" ]; then
    archive=$work/source.tar.gz
    curl -fsSL https://pub.dev/api/archives/window_manager-0.5.2.tar.gz -o "$archive"
fi
echo "05c231fd7b23d2380f14c5cc10b7b93d60d4fa4a2fb4e0f032de27e44b5560e9  $archive" | sha256sum -c -
tar xf "$archive" -C "$work" linux LICENSE
patch -d "$work" -p1 <"$root/tools/localsend-small-output.patch"
sysroot=${PEN_SYSROOT:-/opt/pen-mobile-build/sysroot}
headers=${FLUTTER_LINUX_HEADERS:-/opt/pen-mobile-build/flutter/bin/cache/artifacts/engine/linux-arm64-release}
export PKG_CONFIG_SYSROOT_DIR=$sysroot
export PKG_CONFIG_LIBDIR=$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:$sysroot/usr/share/pkgconfig
clang++ --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld \
    -shared -O2 -fPIC -fvisibility=hidden -DFLUTTER_PLUGIN_IMPL \
    -I"$headers" $(pkg-config --cflags gtk+-3.0) "$work/linux/window_manager_plugin.cc" \
    -L"$bundle/lib" -lflutter_linux_gtk $(pkg-config --libs gtk+-3.0) \
    -Wl,-z,defs -Wl,-soname,libwindow_manager_plugin.so -o "$work/libwindow_manager_plugin.so"
install -m 644 "$work/libwindow_manager_plugin.so" "$bundle/lib/libwindow_manager_plugin.so"
install -m 644 "$work/LICENSE" "$bundle/window-manager-LICENSE"
