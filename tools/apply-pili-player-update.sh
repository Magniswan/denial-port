#!/bin/sh
# Update the AOT image and any supplied pen runner and video plugin.
set -eu
patch=$1
case "${2:-}" in ''|--no-backup) ;; *) exit 64 ;; esac
root=/userdisk/denial
test "$(uname -m)" = aarch64
test "$(uname -r)" = 5.10.160
grep -q 'rockchip,rk3562-orange-v10' /proc/device-tree/compatible
(cd "$patch" && sha256sum -c SHA256SUMS)
exec 9>"$root/pili-player-update.lock"
flock -n 9 || { echo 'Another PiliPlus update is running' >&2; exit 75; }
release=$(readlink -f "$root/current")
case "$release" in "$root"/releases/*) ;; *) exit 93 ;; esac
bundle=desktop-apps/opt/piliplus
targets="$bundle/lib/libapp.so"
if [ -f "$patch/piliplus" ]; then targets="$targets $bundle/piliplus"; fi
if [ -f "$patch/libmedia_kit_video_plugin.so" ]; then
    targets="$targets $bundle/lib/libmedia_kit_video_plugin.so"
fi
for script in audio-runtime.sh run-denial.sh; do
    if [ -f "$patch/$script" ]; then
        sh -n "$patch/$script"
        targets="$targets $script"
    fi
done
if [ -f "$patch/display-session" ]; then targets="$targets display-session"; fi
hash=$(sha256sum "$patch/SHA256SUMS" | awk '{print $1}')
backup=
if [ "${2:-}" != --no-backup ]; then
    backup=$root/backups/pili-player-20261206/$hash
    mkdir -p "$backup"
    if [ ! -e "$backup/files.sha256" ]; then
        cp -p "$release/files.sha256" "$backup/files.sha256.next"
        mv "$backup/files.sha256.next" "$backup/files.sha256"
        printf '%s\n' "$release" >"$backup/release.txt"
    fi
fi
for target in $targets; do
    name=${target##*/}
    if [ -n "$backup" ] && [ ! -e "$backup/$name" ]; then
        cp -p "$release/$target" "$backup/$name.next"
        mv "$backup/$name.next" "$backup/$name"
    fi
    expected=$(awk -v name="$name" '$2 == name {print $1}' "$patch/SHA256SUMS")
    cp "$patch/$name" "$release/$target.next"
    test "$(sha256sum "$release/$target.next" | awk '{print $1}')" = "$expected"
    if [ -x "$release/$target" ]; then chmod 755 "$release/$target.next"; fi
done
for process in /proc/[0-9]*; do
    case "$(readlink "$process/exe" 2>/dev/null || :)" in
        */opt/piliplus/piliplus|*/opt/piliplus/piliplus\ \(deleted\))
            kill -TERM "${process##*/}" ;;
    esac
done
for attempt in 1 2 3 4 5; do
    running=0
    for process in /proc/[0-9]*; do
        case "$(readlink "$process/exe" 2>/dev/null || :)" in
            */opt/piliplus/piliplus|*/opt/piliplus/piliplus\ \(deleted\)) running=1 ;;
        esac
    done
    [ "$running" = 1 ] || break
    sleep 1
done
if [ "$running" = 1 ]; then
    for process in /proc/[0-9]*; do
        case "$(readlink "$process/exe" 2>/dev/null || :)" in
            */opt/piliplus/piliplus|*/opt/piliplus/piliplus\ \(deleted\))
                kill -KILL "${process##*/}" ;;
        esac
    done
    sleep 1
fi
for process in /proc/[0-9]*; do
    case "$(readlink "$process/exe" 2>/dev/null || :)" in
        */opt/piliplus/piliplus|*/opt/piliplus/piliplus\ \(deleted\))
            echo 'PiliPlus is still running; retry this update.' >&2; exit 75 ;;
    esac
done
awk -v targets="$targets" '
    BEGIN { n = split(targets, list, " "); for (i = 1; i <= n; i++) replace[list[i]] = 1 }
    !($2 in replace) { print }
' "$release/files.sha256" >"$release/files.sha256.next"
for target in $targets; do
    name=${target##*/}
    awk -v name="$name" -v target="$target" '$2 == name {print $1 "  " target}' \
        "$patch/SHA256SUMS" >>"$release/files.sha256.next"
done
for target in $targets; do mv -f "$release/$target.next" "$release/$target"; done
mv -f "$release/files.sha256.next" "$release/files.sha256"
sync
echo "PILIPLUS_PLAYER_APPLIED sha256=$hash backup=$backup"
