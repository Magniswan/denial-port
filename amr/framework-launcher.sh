#!/bin/sh
set -eu
[ "$#" -eq 4 ] || exit 2
case "$3" in status|desktop|install|repair|report|check|launcher|history|storage|uninstall|purge|assist-open-900|assist-open-3600|assist-open-14400|assist-open-43200|assist-open-86400|assist-close|assist-local|assist-allow-????????????????|assist-poll) ;; *) exit 2 ;; esac
exec /bin/sh "$1/install-online.sh" "$@"
