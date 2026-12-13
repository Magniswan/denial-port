#!/bin/sh
# Build on the WSL filesystem, keeping the Windows checkout authoritative.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
work=${DENIAL_LINUX_BUILD_ROOT:-/opt/pen-mobile-build}
mkdir -p "$work/denial/compositor" "$work/denial-port/tools"
rsync -a --delete --exclude=target --exclude=.git "$root/../denial/compositor/" "$work/denial/compositor/"
ln -sfn "$root/../denial/packages" "$work/denial/packages"
ln -sfn "$root/../denial/packaging" "$work/denial/packaging"
if [ ! -e "$work/denial/protocol" ]; then
    ln -sfn "$root/../denial/protocol" "$work/denial/protocol"
fi
# The existing build adapter expects these relative locations.
ln -sfn "$root/dist" "$work/denial-port/dist"
cp "$root/tools/build-compositor.sh" "$work/denial-port/tools/build-compositor.sh"
export DENIAL_CATALOG_SOURCE="$root/catalog"
sh "$work/denial-port/tools/build-compositor.sh"
