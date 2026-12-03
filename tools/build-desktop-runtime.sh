#!/bin/sh
# Stage the private GTK/Mesa runtime, ARM64 Flutter apps, and hardware tools.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
downloads=${PEN_PORT_DOWNLOADS:-$root/../downloads}
packages=$downloads/desktop-arm64
stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
runtime=$stage/desktop-apps
mkdir -p "$runtime"
test -s "$packages/inventory.tsv"

extract() {
    printf '%s  %s\n' "$1" "$2" | sha256sum -c --status -
    dpkg-deb -x "$2" "$runtime"
}

tab=$(printf '\t')
while IFS="$tab" read -r name version sha file; do
    case "$name" in
        lib*|mesa-vulkan-drivers|gsettings-desktop-schemas|shared-mime-info|adwaita-icon-theme|hicolor-icon-theme|xdg-user-dirs|at-spi2-common)
            extract "$sha" "$packages/$file"
            ;;
    esac
done <"$packages/inventory.tsv"
cp "$packages/inventory.tsv" "$runtime/debian-packages.tsv"
while IFS="$tab" read -r name version sha file; do
    case "$name" in
        libgl1-mesa-dri|libdrm-amdgpu1|libdrm-nouveau2|libdrm-radeon1|libsensors5|libgl1|libglx-mesa0|libglx0)
            extract "$sha" "$downloads/pilot-arm64/$file"
            ;;
    esac
done <"$downloads/pilot-arm64/inventory.tsv"

extract 8a54f1dc0f70ef4d9fa3037a29e8713d5580c461675fae9a5ba59b39010513c3 \
    "$downloads/LocalSend-1.19.0-linux-arm-64.deb"
extract a7d47da4ce7c52c252c922cfc6d09e0d827460b7b02d1ae45972c444dc1d7eae \
    "$downloads/Kruftle-0.2.14-arm64.deb"
extract 4b3c6b3bc25530290cf231acac4c85b8806dda53ab6376ab22b3ec511b4fb7a0 \
    "$packages/libopengl0_1.6.0-1_arm64.deb"
hardware=$downloads/hardware-arm64
extract 348b16e9440022ec2c49ebeca7b425e0d314c4e72cd3864ab953b9ac52c8012f "$hardware/yad_0.40.0-1+b1_arm64.deb"
extract 7eded381ae52085b5c9b0ba19c6207526a39ad582665b822abc491d8aa34810f "$hardware/v4l-utils_1.22.1-5+b2_arm64.deb"
extract d13506f18e38cf9f2b142d1d0ee6bee915f196e853c3112c39c129e14b7325f7 "$hardware/libv4l-0_1.22.1-5+b2_arm64.deb"
extract d69cdd1de75372a9dcf31b7d480443e6d086c1c70fb10df25a356d05bccf0940 "$hardware/libv4l2rds0_1.22.1-5+b2_arm64.deb"
extract f2fb928ac0bad111191ac8460edca2217c33bd1e3c23e7315e1f52dfe52f1469 "$hardware/libv4lconvert0_1.22.1-5+b2_arm64.deb"
# Use only the userspace client. The firmware owns the radio and supplicant.
wpa=$hardware/wpasupplicant_2.10-12+deb12u3_arm64.deb
printf '%s  %s\n' 1902b606e0d895f689591a2c05e0ae3d98ee267f3dd38432762322baaef0d707 "$wpa" | sha256sum -c --status -
dpkg-deb -x "$wpa" "$stage/wpa-client"
install -m 755 "$stage/wpa-client/sbin/wpa_cli" "$runtime/usr/bin/wpa_cli"
install -m 755 "$stage/wpa-client/usr/bin/wpa_passphrase" "$runtime/usr/bin/wpa_passphrase"
cp -a "$stage/wpa-client/usr/share/doc/wpasupplicant" "$runtime/usr/share/doc/"

notes=${PEN_NOTES_DIST:-$root/../pen-shell/dist}
for component in bin/pen-wayland lib/libapp.so lib/libflutter_engine.so data/icudtl.dat; do
    test -s "$notes/notes/$component"
done
install -d "$runtime/opt/pen-notes"
cp -a "$notes/notes/." "$runtime/opt/pen-notes/"
chmod 755 "$runtime/opt/pen-notes/bin/pen-wayland"
cp -a "$notes/licenses" "$runtime/opt/pen-notes/"
while IFS="$tab" read -r name version sha file; do
    if [ "$name" = fonts-dejavu-core ]; then
        extract "$sha" "$downloads/pilot-arm64/$file"
        break
    fi
done <"$downloads/pilot-arm64/inventory.tsv"

libs=$runtime/usr/lib/aarch64-linux-gnu
test -f "$libs/libEGL_mesa.so.0"
test -f "$libs/libOpenGL.so.0"
test -f "$libs/dri/swrast_dri.so"
test -f "$libs/libvulkan_lvp.so"
test -f "$runtime/usr/share/vulkan/icd.d/lvp_icd.aarch64.json"
test -f "$runtime/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf"
glib-compile-schemas "$runtime/usr/share/glib-2.0/schemas"
update-mime-database "$runtime/usr/share/mime"
printf 'arm64-desktop-v2\n' >"$runtime/desktop-runtime-version"

mkdir -p "$root/dist"
tar -czf "$root/dist/denial-desktop-apps-arm64.tar.gz" -C "$stage" desktop-apps
(cd "$root/dist" && sha256sum denial-desktop-apps-arm64.tar.gz > desktop-apps.sha256)
