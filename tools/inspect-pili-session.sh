#!/bin/sh
set -eu
root=/userdisk/denial
app=
for process in /proc/[0-9]*; do
    target=$(readlink "$process/exe" 2>/dev/null || :)
    case "$target" in */opt/piliplus/piliplus|*/opt/piliplus/piliplus\ \(deleted\)) app=${process##*/}; break ;; esac
done
[ -n "$app" ] || { echo 'No running PiliPlus'; exit 1; }
echo "PILIPLUS_PID=$app"
while IFS= read -r -d '' entry; do
    case "$entry" in HOME=*|XDG_*=*|PULSE_*=*) export "$entry" ;; esac
done <"/proc/$app/environ"
echo 'RENDERER_LIBRARIES'
grep -E 'mali|swrast|libEGL|libGLES|libGLX|libfontconfig' "/proc/$app/maps" | awk '{print $NF}' | sort -u
echo 'APP_LOG_TARGETS'
readlink "/proc/$app/fd/1" "/proc/$app/fd/2" || :
echo 'AUDIO_SINKS'
pactl list short sinks || :
echo 'AUDIO_STREAMS'
pactl list short sink-inputs || :
echo 'AUDIO_WORKERS'
ps | grep -E 'aplay|pulseaudio' | grep -v grep || :
