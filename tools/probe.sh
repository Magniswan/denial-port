#!/bin/sh
# Run the official binary and engine ABI probe without opening DRM or input.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
libs=$root/system/usr/lib/aarch64-linux-gnu:$root/system/lib/aarch64-linux-gnu
loader=$root/system/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1
bundle=$root/denial/usr/lib/denial/flutter
binary=$root/denial/usr/bin/deniald
export LD_LIBRARY_PATH=
test -x "$loader"
test -s "$bundle/lib/libapp.so"
run() {
  if [ -n "${PEN_QEMU_AARCH64:-}" ]; then
    "$PEN_QEMU_AARCH64" "$loader" --inhibit-cache --library-path "$libs" "$@"
  else
    test "$(uname -m)" = aarch64
    "$loader" --inhibit-cache --library-path "$libs" "$@"
  fi
}
run --version | head -1
run --list "$binary"
run "$binary" --version
run "$root/tools/engine-check" "$bundle/lib/libflutter_engine.so"
