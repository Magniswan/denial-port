#!/bin/sh
# Minimal private XDG directory helper for this firmware's PiliPlus bundle.
set -eu
case "${1:-}" in
    DOCUMENTS) printf '%s/Documents\n' "$HOME" ;;
    DOWNLOAD) printf '%s/Downloads\n' "$HOME" ;;
    *) printf '%s\n' "$HOME" ;;
esac
