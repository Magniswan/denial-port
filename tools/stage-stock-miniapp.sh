#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
app=$root/apps/stock-miniapp
out=$root/build/stock-miniapp
desktop=$1/tree/desktop-apps
bundle=$desktop/opt/stock-miniapp
bash "$app/build.sh"
# Only ship our window and adapter, never the local firmware test fixtures.
install -d "$bundle"
install -m755 "$out/stock-window" "$app/launch.sh" "$bundle/"
install -m644 "$out/falcon-window.so" "$bundle/"
install -Dm755 "$app/denial-app-stock-miniapp" "$desktop/bin/denial-app-stock-miniapp"
install -Dm644 "$app/stock-miniapp.desktop" "$desktop/usr/share/applications/stock-miniapp.desktop"
install -Dm644 "$app/stock.svg" "$desktop/usr/share/icons/hicolor/scalable/apps/pen.stock.svg"
