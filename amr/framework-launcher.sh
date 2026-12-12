#!/bin/sh
set -eu
[ "$#" -eq 4 ] || exit 2
case "$3" in status|desktop|install|repair|report|check|launcher|history|storage|uninstall|purge|welcome-on|welcome-off|welcome-seen|assist-open|assist-close|assist-local|assist-allow-????????????????|assist-poll) ;; *) exit 2 ;; esac
exec /bin/sh "$1/install-online.sh" "$@"
