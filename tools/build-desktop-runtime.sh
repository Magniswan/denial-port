#!/bin/sh
# Stage the private GTK/Mesa runtime and two upstream Linux ARM64 releases.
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
printf 'arm64-desktop-v1\n' >"$runtime/desktop-runtime-version"

mkdir -p "$root/dist"
tar -czf "$root/dist/denial-desktop-apps-arm64.tar.gz" -C "$stage" desktop-apps
(cd "$root/dist" && sha256sum denial-desktop-apps-arm64.tar.gz > desktop-apps.sha256)
