#!/bin/bash
set -euo pipefail
port=$(cd "$(dirname "$0")/.." && pwd)
work=/opt/pen-mobile-build
src=$work/yeteasemusic
sdk=$work/flutter
sysroot=$work/sysroot
rev=488ec2d27bea97a421df0114078136a1fe6b66a0
mkdir -p "$src"
git -C "$port/../yeteasemusic" archive "$rev" | tar -x -C "$src"
export PATH=/opt/denial-rust/toolchain/bin:$PATH CARGO_HOME=/opt/denial-rust/cargo
export PKG_CONFIG_SYSROOT_DIR=$sysroot
export PKG_CONFIG_LIBDIR=$sysroot/usr/lib/aarch64-linux-gnu/pkgconfig:$sysroot/usr/share/pkgconfig
export PKG_CONFIG_ALLOW_CROSS=1
export CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=$src/link-arm64
cat >"$src/link-arm64" <<'EOF'
#!/bin/sh
exec clang --target=aarch64-linux-gnu --sysroot=/opt/pen-mobile-build/sysroot --gcc-toolchain=/opt/pen-mobile-build/sysroot/usr -fuse-ld=lld "$@"
EOF
chmod +x "$src/link-arm64"
export CC_aarch64_unknown_linux_gnu=$src/link-arm64 AR_aarch64_unknown_linux_gnu=llvm-ar-18
cd "$src"
patch -p1 <"$port/tools/yetease-pen.patch"
patch -p1 <"$port/tools/yetease-playback.patch"
sh "$port/tools/apply-app-notifications.sh" yetease "$src"
cargo build --locked --release --target aarch64-unknown-linux-gnu -p rust_lib_app -j6 &
cargo_pid=$!
cd app
"$sdk/bin/flutter" pub get "$@"
wait "$cargo_pid"
# Use the target library already built with the same Cargo.lock and ARM64 sysroot.
printf 'set(rust_lib_app_bundled_libraries "%s" PARENT_SCOPE)\n' \
    "$src/target/aarch64-unknown-linux-gnu/release/librust_lib_app.so" >rust_builder/linux/CMakeLists.txt
export CFLAGS="--sysroot=$sysroot --gcc-toolchain=$sysroot/usr"
export CXXFLAGS=$CFLAGS LDFLAGS="$CFLAGS -fuse-ld=lld" CMAKE_BUILD_PARALLEL_LEVEL=6
"$sdk/bin/flutter" build linux --dart-define=YETEASE_PEN=true --release --target-platform=linux-arm64 --target-sysroot="$sysroot" --no-pub
bundle=build/linux/arm64/release/bundle
install -m 644 "$src/LICENSE" "$bundle/YetEaseMusic-LICENSE"
tar czf "$port/build/yeteasemusic-arm64.tar.gz" -C "$bundle" .
