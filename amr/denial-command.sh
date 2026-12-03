#!/bin/sh
set -eu

exec "$DENIAL_PORT_LOADER" --inhibit-cache --library-path "$DENIAL_PORT_LIBRARY_PATH" \
    "$DENIAL_PORT_COMPOSITOR" "$@"
