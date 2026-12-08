#!/bin/bash
set -euo pipefail
port=$(cd "$(dirname "$0")/.." && pwd)
work=/opt/pen-mobile-build/fluffychat-2.11.6
sdk=/opt/pen-mobile-build/flutter
sysroot=/opt/pen-mobile-build/sysroot
checkout=${FLUFFYCHAT_SOURCE:-$port/../fluffychat}
inputs=$port/../downloads
mkdir -p "$work"/{src,debs,native,toolbin}
# Copy just source files, including the current pen adaptations.
git -C "$checkout" ls-files -z | tar -C "$checkout" --null -T - -cf - | tar -C "$work/src" -xf -
printf '%s  %s\n' 480f2eb943e0b951126e29e3ca160eaef28315555c95d992b521776d302c0938 \
  "$inputs/fluffychat-2.11.6-linux-arm64.tar.gz" | sha256sum -c -
tar -xf "$inputs/fluffychat-2.11.6-linux-arm64.tar.gz" -C "$work/native"
(cd "$inputs/fluffychat-native" && sha256sum -c "$port/tools/fluffychat-inputs.sha256")
for deb in "$inputs"/fluffychat-native/*.deb; do dpkg-deb -x "$deb" "$work/debs"; done
for lang in gcc g++; do
  compiler=clang
  [[ $lang != g++ ]] || compiler=clang++
  printf '#!/bin/sh\nexec %s --target=aarch64-linux-gnu --sysroot="%s" --gcc-toolchain="%s/usr" -fuse-ld=lld "$@"\n' \
    "$compiler" "$sysroot" "$sysroot" >"$work/toolbin/aarch64-linux-gnu-$lang"
  chmod 755 "$work/toolbin/aarch64-linux-gnu-$lang"
done
cd "$work/src"
# The device loads our SQLCipher, linked with local SQLite symbol resolution.
sed -i '/^      source: sqlcipher$/c\      source: system\n      name: sqlcipher' pubspec.yaml
export PATH=$work/toolbin:$PATH
"$sdk/bin/flutter" pub get --enforce-lockfile "$@"
defines=$(printf %s DENIAL_PEN=true | base64 -w0)
"$sdk/bin/flutter" assemble --output=build/pen -dTargetPlatform=linux-arm64 -dBuildMode=release \
  -dTargetFile=lib/main.dart -dDartDefines="$defines" -dTreeShakeIcons=false \
  release_bundle_linux-arm64_assets
bash "$port/tools/build-fluffychat-native.sh"
