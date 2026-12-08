#!/bin/sh
# Install the desktop-owned catalog client into the required program component.
set -eu
port=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
kit=$1/app-center
mkdir -p "$kit"
cp "$port/amr/app-center.sh" "$kit/bridge.sh"
cp "$port/amr/install-online.sh" "$port/amr/install-profile.conf" "$kit/"
sh "$port/tools/build-fetch.sh" "$kit"
python3 "$port/catalog/profile_catalog.py" falcon-aarch64-glibc "$kit/profiles.json"
chmod 755 "$kit/denial-fetch" "$kit/bridge.sh" "$kit/install-online.sh"
