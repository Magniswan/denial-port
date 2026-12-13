#!/bin/sh
# Build only the compositor against the same ARM64 libraries shipped in AMR.
# Requires the locally provisioned Rust toolchain with the AArch64 target.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
export PATH=${PEN_RUST_ROOT:-/opt/denial-rust/toolchain}/bin:/usr/bin:/bin
export CARGO_HOME=${CARGO_HOME:-/opt/denial-rust/cargo}
export CARGO_TARGET_DIR=${CARGO_TARGET_DIR:-/opt/denial-rust/target}
export PKG_CONFIG_ALLOW_CROSS=1
export PKG_CONFIG_PATH=$CARGO_HOME/panel-pkgconfig
native=$CARGO_HOME/panel-native
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=${PEN_PORT_CC:-/mnt/d/CodexWork/flutter-rk3562/tools/aarch64--glibc--stable-2018.11-1/bin/aarch64-buildroot-linux-gnu-gcc}
runtime=$root/dist/runtime/system
mkdir -p "$PKG_CONFIG_PATH" "$native"
for library in udev:libudev:252 seat:libseat:0.7.0 input:libinput:1.22.1 gbm:gbm:22.3.6 xkbcommon:xkbcommon:1.5.0 drm:libdrm:2.4.114 wayland-client:wayland-client:1.23.0; do
    name=${library%%:*}
    tail=${library#*:}
    pc=${tail%%:*}
    version=${tail#*:}
    binary=$(find "$runtime/usr/lib/aarch64-linux-gnu" "$runtime/lib/aarch64-linux-gnu" -maxdepth 1 -name "lib$name.so.*" | head -n1)
    test -n "$binary"
    ln -sf "$binary" "$native/lib$name.so"
    printf 'Name: %s\nDescription: Denial staged ARM64 runtime\nVersion: %s\nLibs: -L%s -l%s\n' "$pc" "$version" "$native" "$name" >"$PKG_CONFIG_PATH/$pc.pc"
done
jobs=$(nproc)
jobs=$((jobs > 4 ? jobs - 4 : 1))
export RUSTFLAGS="-L native=$native -C link-arg=-Wl,--allow-shlib-undefined"
boards=$(cd "${DENIAL_CATALOG_SOURCE:-$root/catalog}" && python3 -c 'from profile_catalog import load_catalog; print(";".join(p["compatible"] for p in load_catalog()[0].values() if p.get("hardware",{}).get("sessionAuth")))')
export DENIAL_PEN_BOARDS="$boards"
cargo build --release --locked --target aarch64-unknown-linux-gnu \
    --no-default-features --features flutter --bin deniald -j "$jobs" \
    --manifest-path "$root/../denial/compositor/Cargo.toml"
cp "$CARGO_TARGET_DIR/aarch64-unknown-linux-gnu/release/deniald" "${DENIAL_COMPOSITOR_OUT:-$root/dist/deniald-panel-candidate}"
