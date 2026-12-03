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
        lib*|mesa-vulkan-drivers|gsettings-desktop-schemas|shared-mime-info|adwaita-icon-theme|hicolor-icon-theme|xdg-user-dirs)
            extract "$sha" "$packages/$file"
            ;;
    esac
done <"$packages/inventory.tsv"
cp "$packages/inventory.tsv" "$runtime/debian-packages.tsv"

extract 8a54f1dc0f70ef4d9fa3037a29e8713d5580c461675fae9a5ba59b39010513c3 \
    "$downloads/LocalSend-1.19.0-linux-arm-64.deb"
extract a7d47da4ce7c52c252c922cfc6d09e0d827460b7b02d1ae45972c444 \
    "$downloads/Kruftle-0.2.14-arm64.deb"

libs=$runtime/usr/lib/aarch64-linux-gnu
test -f "$libs/libEGL_mesa.so.0"
test -f "$libs/dri/swrast_dri.so"
test -f "$libs/libvulkan_lvp.so"
test -f "$runtime/usr/share/vulkan/icd.d/lvp_icd.aarch64.json"
glib-compile-schemas "$runtime/usr/share/glib-2.0/schemas"
printf 'arm64-desktop-v1\n' >"$runtime/desktop-runtime-version"

mkdir -p "$root/dist"
tar -czf "$root/dist/denial-desktop-apps-arm64.tar.gz" -C "$stage" desktop-apps
(cd "$root/dist" && sha256sum denial-desktop-apps-arm64.tar.gz > desktop-apps.sha256)
