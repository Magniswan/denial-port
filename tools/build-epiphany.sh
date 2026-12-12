#!/bin/bash
set -euo pipefail
port=$(cd "$(dirname "$0")/.." && pwd)
app=$port/apps/epiphany
work=${EPIPHANY_BUILD:-/opt/pen-mobile-build/epiphany-port}
sysroot=${PEN_SYSROOT:-/opt/pen-mobile-build/sysroot}
sdk=${FLUTTER_ROOT:-/opt/pen-mobile-build/flutter}
inputs=${EPIPHANY_INPUTS:-$port/build/epiphany-inputs}
engine=$sdk/bin/cache/artifacts/engine/linux-arm64-release
mkdir -p "$work"/{source,pc,flutter-ui}
cd "$inputs"
sha256sum -c "$app/inputs.sha256"
while read -r digest file; do
  case "$file" in ./*-dev_*.deb|./libdazzle*.deb|./libhandy*.deb|./libportal*.deb|./libgcr*.deb|./libgck*.deb)
    dpkg-deb -x "$file" "$sysroot" ;;
  esac
done < "$app/inputs.sha256"
tar -xJf epiphany-browser_43.1.orig.tar.xz --strip-components=1 -C "$work/source"
patch --no-backup-if-mismatch -s -p1 -d "$work/source" < "$app/gnome-web.patch"
cp "$app/native/pen-"{toolbar,library}.{c,h} "$work/source/src/"
cat > "$work/pc/flutter-embedder.pc" <<'PC'
Name: flutter-embedder
Description: Flutter GTK embedder
Version: 3.47.9
Libs: -lflutter_linux_gtk
PC
cat > "$work/cross.ini" <<EOF
[binaries]
c = ['clang', '--target=aarch64-linux-gnu', '--sysroot=$sysroot', '--gcc-toolchain=$sysroot/usr', '-fuse-ld=lld']
ar = 'llvm-ar-18'
strip = 'llvm-strip-18'
pkgconfig = 'pkg-config'
[properties]
sys_root = '$sysroot'
pkg_config_libdir = ['$work/pc', '$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig', '$sysroot/usr/share/pkgconfig']
needs_exe_wrapper = true
[built-in options]
c_args = ['-I$engine']
c_link_args = ['-L$engine']
[host_machine]
system = 'linux'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
EOF
cd "$work"
if [ -d host/usr/lib/python3/dist-packages ]; then
  export PATH="$work/host/usr/bin:$PATH"
  export PYTHONPATH="$work/host/usr/lib/python3/dist-packages${PYTHONPATH:+:$PYTHONPATH}"
  export LD_LIBRARY_PATH="$work/host/usr/lib/x86_64-linux-gnu${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi
setup=()
if [ -f build/meson-private/coredata.dat ]; then setup+=(--reconfigure); fi
meson setup "${setup[@]}" --cross-file cross.ini --buildtype=release --prefix=/usr -Dunit_tests=disabled build source
ninja -j"${EPIPHANY_BUILD_JOBS:-8}" -C build src/epiphany src/ephy-profile-migrator embed/web-process-extension/libephywebprocessextension.so embed/web-process-extension/libephywebextension.so
clang --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld \
    -O2 -Wall -Wextra -Werror -static -s "$app/native/launch.c" -o build/launch
mali=${PEN_MALI_LIBS:-$port/../../flutter-rk3562/device-package/payload/mali}
pen_cc=${PEN_PORT_CC:-$port/../../flutter-rk3562/tools/aarch64--glibc--stable-2018.11-1/bin/aarch64-buildroot-linux-gnu-gcc}
# The firmware's Mali DSO has an out-of-order symbol table accepted by GNU ld.
clang --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" --ld-path="$("$pen_cc" -print-prog-name=ld)" \
    -O2 -Wall -Wextra -Werror -shared -fPIC "$app/native/web-egl.c" -Wl,-Bsymbolic-functions,-soname,libEGL.so.1 \
    -Wl,--no-as-needed -L"$mali" -l:libmali_hook.so.1 -l:libmali.so.1 -Wl,--as-needed \
    -ldl -lpthread -o build/libdenial-web-egl.so
mkdir -p build/gtk-egl/include
cp /usr/include/wayland-client{,-core,-protocol}.h /usr/include/wayland-{util,version}.h /usr/include/gbm.h build/gtk-egl/include/
wayland-scanner client-header "$port/amr/protocols/linux-dmabuf-v1.xml" build/gtk-egl/dmabuf.h
wayland-scanner private-code "$port/amr/protocols/linux-dmabuf-v1.xml" build/gtk-egl/dmabuf.c
"$pen_cc" -std=gnu11 -O2 -Wall -Wextra -Werror -shared -fPIC -Wl,-Bsymbolic-functions,-soname,libEGL.so.1 \
    -Wl,--no-as-needed -Ibuild/gtk-egl/include -Ibuild/gtk-egl "$app/native/gtk-egl.c" build/gtk-egl/dmabuf.c \
    "$port/dist/runtime/system/usr/lib/aarch64-linux-gnu/libwayland-client.so.0" -L"$mali" -l:libmali.so.1 -l:libgbm.so.1 \
    -ldl -o build/libdenial-web-gtk-egl.so
cp -r "$app/lib" "$app/pubspec.yaml" "$app/pubspec.lock" flutter-ui/
cd flutter-ui
"$sdk/bin/flutter" pub get --enforce-lockfile --offline
"$sdk/bin/flutter" assemble --output=build/pen -dTargetPlatform=linux-arm64 -dBuildMode=release \
    -dTargetFile=lib/main.dart -dTreeShakeIcons=false release_bundle_linux-arm64_assets
