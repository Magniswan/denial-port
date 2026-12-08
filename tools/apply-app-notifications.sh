#!/bin/sh
set -eu
port=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
app=$1
src=$2
case "$app" in
  localsend|yetease) lib=$src/app/lib ;;
  piliplus) lib=$src/lib ;;
  *) exit 2 ;;
esac
patch=$port/tools/$app-notifications.patch
if ! (cd "$src" && patch --dry-run -R -f -p1 <"$patch") >/dev/null 2>&1; then
  (cd "$src" && patch --forward -p1 <"$patch")
fi
install -m644 "$port/amr/pen_notifications.dart" "$lib/pen_notifications.dart"
