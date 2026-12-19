#!/bin/sh
set -eu
[ "$#" -eq 4 ] || exit 2
case "$3" in status|desktop|install|update|repair|check|launcher|history|support|storage|uninstall|purge|assist-open-900|assist-open-3600|assist-open-14400|assist-open-43200|assist-open-86400|assist-close|assist-allow-????????????????|assist-poll) ;; *) exit 2 ;; esac
# JSAPI holds launch.lock. The in-desktop app center uses install-online.sh
# directly and may still be executing files from the previous release.
case "$3" in status|update|install|repair) export DENIAL_LAUNCHER_MAINTENANCE=1 ;; esac
exec /bin/sh "$1/install-online.sh" "$@"
