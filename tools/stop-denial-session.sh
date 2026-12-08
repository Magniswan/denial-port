#!/bin/sh
set -eu
root=/userdisk/denial
release=$(readlink -f "$root/current")
case "$release" in "$root"/releases/*) ;; *) exit 93 ;; esac
for process in /proc/[0-9]*; do
    [ -r "$process/maps" ] || continue
    case "$(readlink "$process/exe" 2>/dev/null || :)" in
        */ld-linux-aarch64.so.1)
            if tr '\000' '\n' <"$process/cmdline" | grep -Fxq "$release/deniald" &&
               grep -Fq "$release/denial-shell-aot.so" "$process/maps"; then
                echo "Stopping Denial compositor ${process##*/}"
                kill -TERM "${process##*/}"
            fi ;;
    esac
done
