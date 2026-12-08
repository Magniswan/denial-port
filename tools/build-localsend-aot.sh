#!/bin/bash
set -euo pipefail
port=$(cd "$(dirname "$0")/.." && pwd)
work=/opt/pen-mobile-build
sdk=$work/flutter
src=$work/localsend-1.19.0
mkdir -p "$src"
cp -r "$port/build/localsend-1.19.0/." "$src/"
patch -d "$src" -p1 <"$port/tools/localsend-pen-renderer.patch"
sh "$port/tools/apply-app-notifications.sh" localsend "$src"
cd "$src/app"
"$sdk/bin/flutter" pub get "$@"
"$sdk/bin/flutter" assemble --output=build/pen -dTargetPlatform=linux-arm64 \
    -dBuildMode=release -dTargetFile=lib/main.dart -dTreeShakeIcons=false \
    release_bundle_linux-arm64_assets
# Keep the shipped plugins and register them with a runner built against the
# same GTK engine as the AOT. The runner sets the project's renderer before FlView.
native=$(mktemp -d)
trap 'rm -rf "$native"' EXIT
tar -xf "$port/dist/mobile-session/localsend.tar.gz" -C "$native" localsend_app/lib
sysroot=$work/sysroot
engine=$sdk/bin/cache/artifacts/engine/linux-arm64-release
export PKG_CONFIG_SYSROOT_DIR=$sysroot
export PKG_CONFIG_LIBDIR=$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:$sysroot/usr/share/pkgconfig
includes=()
for include in linux/flutter/ephemeral/.plugin_symlinks/*/linux/include; do
    includes+=("-I$include")
done
plugins=()
for plugin in "$native"/localsend_app/lib/lib*_plugin.so; do
    plugins+=("-l:${plugin##*/}")
done
clang++ --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld \
    -std=c++14 -O2 -DNDEBUG '-DAPPLICATION_ID="org.localsend.localsend_app"' \
    -Ilinux -I"$engine" "${includes[@]}" $(pkg-config --cflags gtk+-3.0) \
    linux/main.cc linux/my_application.cc linux/flutter/generated_plugin_registrant.cc \
    -L"$engine" -L"$native/localsend_app/lib" -Wl,--as-needed -lflutter_linux_gtk \
    "${plugins[@]}" $(pkg-config --libs gtk+-3.0) '-Wl,-rpath,$ORIGIN/lib' -o build/pen/localsend_app
tar czf "$port/build/localsend-gtk-aot.tar.gz" -C build/pen localsend_app lib/libapp.so flutter_assets
