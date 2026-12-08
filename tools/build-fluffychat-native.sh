#!/bin/bash
set -euo pipefail
port=$(cd "$(dirname "$0")/.." && pwd)
work=/opt/pen-mobile-build/fluffychat-2.11.6
src=$work/src
base=$work/base
sdk=/opt/pen-mobile-build/flutter
sysroot=/opt/pen-mobile-build/sysroot
engine=$sdk/bin/cache/artifacts/engine/linux-arm64-release
upstream=$work/native
tree=$work/parts/fluffychat/tree
desktop=$tree/desktop-apps
bundle=$desktop/opt/fluffychat
native=$bundle/lib
debs=$work/debs
mkdir -p "$native" "$bundle/data" "$bundle/bin" "$bundle/licenses" "$desktop/bin" \
  "$desktop/usr/share/applications" "$desktop/usr/share/icons/hicolor/256x256/apps"
export PKG_CONFIG_SYSROOT_DIR=$sysroot
export PKG_CONFIG_LIBDIR=$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:$sysroot/usr/share/pkgconfig
cc=(clang --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld -O2)
cxx=(clang++ --target=aarch64-linux-gnu --sysroot="$sysroot" --gcc-toolchain="$sysroot/usr" -fuse-ld=lld -O2)
cd "$src"
cmp "$engine/libflutter_linux_gtk.so" "$upstream/lib/libflutter_linux_gtk.so"
cmp "$base/components/flutter-gtk-3.47.9/data/icudtl.dat" "$upstream/data/icudtl.dat"
ln -sfn ../../../../components/flutter-gtk-3.47.9/lib/libflutter_linux_gtk.so "$native/libflutter_linux_gtk.so"
ln -sfn ../../../../components/flutter-gtk-3.47.9/data/icudtl.dat "$bundle/data/icudtl.dat"
cp -a build/pen/native_assets/linux/*.so "$native/"
cp "$upstream/lib/libvodozemac_bindings_dart.so" "$native/"
# The fullscreen runner owns its window decorations. Upstream libhandy requires newer GLib.
rm -f "$native/libhandy_window_plugin.so" "$native/libhandy_flutter.so"
flutterlibs=$base/components/flutter-gtk-3.47.9/lib
for plugin in desktop_drop desktop_webview_window dynamic_color emoji_picker_flutter file_selector_linux \
    media_kit_libs_linux pasteboard record_linux screen_retriever_linux url_launcher_linux window_manager window_to_front; do
  folder=linux/flutter/ephemeral/.plugin_symlinks/$plugin/linux
  packages=(gtk+-3.0)
  if [[ $plugin == desktop_webview_window ]]; then packages+=(webkit2gtk-4.1 libsoup-3.0); fi
  "${cxx[@]}" -std=c++17 -shared -fPIC -fvisibility=hidden -DFLUTTER_PLUGIN_IMPL -DNDEBUG \
    -I"$engine" -I"$folder/include" $(pkg-config --cflags "${packages[@]}") "$folder"/*.cc \
    -L"$flutterlibs" -lflutter_linux_gtk $(pkg-config --libs "${packages[@]}") -o "$native/lib${plugin}_plugin.so"
done
secure=linux/flutter/ephemeral/.plugin_symlinks/flutter_secure_storage_linux/linux
"${cxx[@]}" -shared -fPIC -DFLUTTER_PLUGIN_IMPL '-DAPPLICATION_ID="chat.fluffy.fluffychat"' -I"$engine" -I"$debs/usr/include/libsecret-1" \
  $(pkg-config --cflags gtk+-3.0) "$secure/flutter_secure_storage_linux_plugin.cc" \
  -L"$flutterlibs" -lflutter_linux_gtk -l:libsecret-1.so.0 $(pkg-config --libs gtk+-3.0) \
  -o "$native/libflutter_secure_storage_linux_plugin.so"
sql=$work/libsqlite3-sys-0.36.0/sqlcipher
tar -xf "$port/../downloads/fluffychat-native/libsqlite3-sys-0.36.0.crate" -C "$work" \
  libsqlite3-sys-0.36.0/sqlcipher/sqlite3.c libsqlite3-sys-0.36.0/sqlcipher/LICENSE
"${cc[@]}" -shared -fPIC -DSQLITE_HAS_CODEC -DHAVE_STDINT_H=1 -DSQLITE_TEMP_STORE=2 -DSQLITE_THREADSAFE=1 \
  -DSQLITE_ENABLE_FTS5 -DSQLITE_ENABLE_RTREE -DSQLITE_ENABLE_UNLOCK_NOTIFY -DSQLITE_ENABLE_COLUMN_METADATA \
  -DSQLITE_EXTRA_INIT=sqlcipher_extra_init -DSQLITE_EXTRA_SHUTDOWN=sqlcipher_extra_shutdown \
  -I"$debs/usr/include" -I"$debs/usr/include/aarch64-linux-gnu" "$sql/sqlite3.c" \
  -Wl,-Bsymbolic -L"$debs/usr/lib/aarch64-linux-gnu" -lcrypto -lm -ldl -lpthread -o "$native/libsqlcipher.so"
install -m644 "$sql/LICENSE" "$bundle/licenses/SQLCipher"
# This build excludes the two RTC plugins from registration and linking.
python3 - "$work/registrant.cc" <<'PY'
from pathlib import Path
import re, sys
s=Path('linux/flutter/generated_plugin_registrant.cc').read_text()
for plugin in ('livekit_client', 'flutter_webrtc', 'handy_window'):
    s,n=re.subn(r'^#include <'+plugin+r'/[^>]+>\n', '', s, flags=re.M)
    assert n == 1, plugin
    s,n=re.subn(r'^  g_autoptr\(FlPluginRegistrar\) '+plugin+r'_registrar =\n[^\n]+\n[^\n]+;\n','',s,flags=re.M)
    assert n == 1, plugin
Path(sys.argv[1]).write_text(s)
PY
includes=(); libs=()
for inc in linux/flutter/ephemeral/.plugin_symlinks/*/linux/include; do includes+=("-I$inc"); done
for lib in "$native"/lib*_plugin.so; do libs+=("-l:${lib##*/}"); done
"${cxx[@]}" -std=c++17 -DNDEBUG '-DAPPLICATION_ID="chat.fluffy.fluffychat"' \
  -Ilinux -Ilinux/flutter -I"$engine" "${includes[@]}" $(pkg-config --cflags gtk+-3.0) linux/main.cc linux/my_application.cc \
  "$work/registrant.cc" -L"$native" -L"$flutterlibs" -Wl,--allow-shlib-undefined -Wl,--as-needed \
  -lflutter_linux_gtk "${libs[@]}" $(pkg-config --libs gtk+-3.0 epoxy) '-Wl,-rpath,$ORIGIN/lib' -o "$bundle/fluffychat"
install -m755 "$debs/usr/bin/pacat" "$bundle/bin/parecord"
install -m755 "$debs/usr/bin/pactl" "$debs/usr/bin/ffmpeg" "$bundle/bin/"
install -m755 "$debs/usr/bin/gnome-keyring-daemon" "$sysroot/usr/bin/gdbus" "$bundle/bin/"
install -m755 "$port/amr/fluffychat-keyring.sh" "$bundle/bin/start-keyring"
for lib in libgck-1.so.0 libgcr-base-3.so.1; do
  install -m644 "$debs/usr/lib/aarch64-linux-gnu/$lib" "$native/$lib"
done
for pkg in pulseaudio-utils ffmpeg libsecret-1-dev gnome-keyring libgck-1-0 libgcr-base-3-1; do
  install -m644 "$debs/usr/share/doc/$pkg/copyright" "$bundle/licenses/$pkg"
done
install -m644 LICENSE "$bundle/licenses/FluffyChat"
install -m644 build/pen/lib/libapp.so "$native/libapp.so"
cp -a build/pen/flutter_assets/. "$bundle/data/flutter_assets/"
ln -sfn ../../desktop-app.sh "$desktop/bin/denial-app-fluffychat"
cp "$port/amr/fluffychat.desktop" "$desktop/usr/share/applications/"
cp assets/logo/img/logo.png "$desktop/usr/share/icons/hicolor/256x256/apps/fluffychat.png"
printf '%s\n' '{"requires":["flutter-gtk-3.47.9","mpv-2","webkitgtk-4.1"]}' > "$work/parts/fluffychat/part.json"
