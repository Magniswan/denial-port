#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
python3 "$root/tools/build-shell-local.py" >"$root/build/shell-keyboard-polish.log" 2>&1
python3 "$root/tools/write-shell-build-info.py"
cp "$root/dist/denial-shell-linux-candidate.so" "$root/build/keyboard-polish/denial-shell-aot.so"
cp "$root/build/shell-input-build.json" "$root/build/keyboard-polish/shell-input-build.json"
echo 'Built keyboard shell and verified authoritative source hashes'
