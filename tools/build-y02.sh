#!/bin/bash
# Compatibility entry point. Use the generic builder for new boards.
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 tools/build-device.py rk3562-y02-v10 "$1" "$2" --gpu "$3" --reuse-rk-codecs --compositor "$4" "${@:5}"
