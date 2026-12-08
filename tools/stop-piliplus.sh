#!/bin/sh
set -eu
for process in /proc/[0-9]*; do
    case "$(readlink "$process/exe" 2>/dev/null || :)" in
        */opt/piliplus/piliplus|*/opt/piliplus/piliplus\ \(deleted\))
            kill -TERM "${process##*/}" ;;
    esac
done
sleep 1
