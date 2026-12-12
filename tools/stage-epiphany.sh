#!/bin/bash
# Stage the optional app against the unpacked release, including shared links.
set -euo pipefail
port=$(cd "$(dirname "$0")/.." && pwd)
work=${EPIPHANY_BUILD:-/opt/pen-mobile-build/epiphany-port}
inputs=${EPIPHANY_INPUTS:-$port/build/epiphany-inputs}
release=${EPIPHANY_RELEASE_TREE:-$work/tree}
app=$port/apps/epiphany
part=${1:?supply a new component output directory}
mkdir "$part"
part=$(cd "$part" && pwd)
desktop=$part/tree/desktop-apps
bundle=$desktop/opt/epiphany
debs=$(mktemp -d)
trap 'rm -rf -- "$debs"' EXIT
cd "$inputs"
sha256sum -c --quiet "$app/inputs.sha256"
while read -r digest file; do
    case "$file" in *-dev_*|*.tar.xz) continue ;; esac
    dpkg-deb -x "$file" "$debs"
done < "$app/inputs.sha256"
arch=aarch64-linux-gnu
lib=$debs/usr/lib/$arch
mkdir -p "$desktop"/{bin,usr/share/applications,usr/share/icons/hicolor/scalable/apps} \
    "$bundle"/{bin,lib,libexec,helpers,data,gtk-egl,web-egl,web-extensions,gio,licenses,gstreamer,share/glib-2.0/schemas}
install -m755 "$work/build/launch" "$bundle/launch"
for name in WebKitNetworkProcess WebKitWebProcess WebKitGPUProcess ephy-profile-migrator; do
    ln -s ../launch "$bundle/helpers/$name"
done
install -m755 "$app/denial-app-epiphany" "$desktop/bin/denial-app-epiphany"
install -m755 "$app/start.sh" "$bundle/start.sh"
install -m755 "$work/build/src/epiphany" "$bundle/bin/"
install -m755 "$work/build/src/ephy-profile-migrator" "$bundle/libexec/"
install -m644 "$work/build"/{src/libephymain,lib/libephymisc,lib/sync/libephysync}.so "$bundle/lib/"
install -m644 "$work/build/libdenial-web-egl.so" "$bundle/web-egl/libEGL.so.1"
install -m644 "$work/build/libdenial-web-gtk-egl.so" "$bundle/gtk-egl/libEGL.so.1"
install -m644 "$work/build/libdenial-web-gtk-egl.so" "$bundle/gtk-egl/libwayland-egl.so.1"
install -m644 "$work/build/embed/web-process-extension/"*.so "$bundle/web-extensions/"
install -m644 "$work/flutter-ui/build/pen/lib/libapp.so" "$bundle/lib/"
cp -R "$work/flutter-ui/build/pen/flutter_assets" "$bundle/data/"
for path in lib/libflutter_linux_gtk.so data/icudtl.dat; do
    ln -s "../../../../components/flutter-gtk-3.47.9/$path" "$bundle/$path"
done
install -m644 "$app/epiphany.desktop" "$desktop/usr/share/applications/"
install -m644 "$work/source/data/icons/hicolor/scalable/apps/org.gnome.Epiphany.svg" \
    "$desktop/usr/share/icons/hicolor/scalable/apps/"
for locale in zh_CN zh_TW; do
    mkdir -p "$bundle/share/locale/$locale/LC_MESSAGES"
    cp "$debs/usr/share/locale/$locale/LC_MESSAGES/"*.mo "$bundle/share/locale/$locale/LC_MESSAGES/"
done
# The other Debian data entry is a dangling link into /etc/gnome.
install -Dm644 "$debs/usr/share/epiphany-browser/default-bookmarks.rdf" \
    "$bundle/share/epiphany-browser/default-bookmarks.rdf"
schema=$bundle/share/glib-2.0/schemas
cp "$work/source/data/org.gnome.epiphany.gschema.xml" "$work/build/data/org.gnome.Epiphany.enums.xml" "$schema/"
glib-compile-schemas --strict "$schema"
install -m644 "$lib/gio/modules/libgiognutls.so" "$bundle/gio/"
printf 'libgiognutls.so: gio-tls-backend\n' > "$bundle/gio/giomodule.cache"
cat "$debs"/usr/share/ca-certificates/mozilla/*.crt > "$bundle/data/ca-certificates.crt"
for name in coreelements playback typefindfunctions app audioconvert audioresample volume \
            videoconvertscale soup gio pulseaudio opus ogg vpx matroska isomp4 wavparse audioparsers; do
    install -m644 "$lib/gstreamer-1.0/libgst$name.so" "$bundle/gstreamer/"
done
for doc in "$debs"/usr/share/doc/*/copyright; do
    install -m644 "$doc" "$bundle/licenses/$(basename "$(dirname "$doc")")"
done
install -m644 "$work/source/COPYING" "$bundle/licenses/Epiphany"
install -m644 "$app/inputs.sha256" "$bundle/licenses/inputs.sha256"
python3 - "$bundle" "$release" "$debs" "${PEN_MALI_LIBS:-$port/../../flutter-rk3562/device-package/payload/mali}" <<'PY'
from pathlib import Path
import re, shutil, subprocess, sys
bundle, release, debs, mali = map(Path, sys.argv[1:])
triplet = 'aarch64-linux-gnu'
shared = [release / 'components/flutter-gtk-3.47.9/lib', release / 'components/webkitgtk-4.1/lib',
          release / 'components/linux-arm64-libs/lib']
shared += [release / root / directory / triplet for root in ('desktop-apps', 'runtime/system')
           for directory in ('usr/lib', 'lib')]
shared += [release / 'gpu-runtime/gpu/mali/lib', mali]
available = {p.name for d in shared for p in d.glob('*.so*') if p.is_file()}
inputs = {p.name: p for d in ('usr/lib', 'lib') for p in (debs / d / triplet).rglob('*.so*') if p.is_file()}
queue = [p for d in ('bin', 'lib', 'libexec', 'gio', 'gstreamer', 'web-extensions', 'gtk-egl', 'web-egl')
         for p in (bundle / d).iterdir() if p.is_file() and p.read_bytes()[:4] == b'\x7fELF']
available.update(p.name for p in queue)
while queue:
    binary = queue.pop()
    dynamic = subprocess.check_output(['readelf', '-d', binary], text=True)
    for name in re.findall(r'\(NEEDED\).*?\[(.*?)\]', dynamic):
        if name in available:
            continue
        if name not in inputs:
            sys.exit(f'{binary.name} requires a missing library: {name}')
        target = bundle / 'lib' / name
        shutil.copyfile(inputs[name], target)
        target.chmod(0o644)
        queue.append(target)
        available.add(name)
PY
printf '%s\n' '{"requires":["flutter-gtk-3.47.9","webkitgtk-4.1","linux-arm64-libs"]}' > "$part/part.json"
