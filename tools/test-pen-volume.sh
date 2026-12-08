#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
export VOLUME_TEST=$scratch
export XDG_STATE_HOME=$scratch/state
export DENIAL_SYS_CONFIG_BIN=$scratch/sysconfig
export DENIAL_HAL_AUDIO_BIN=$scratch/audio
printf '0\n' >"$scratch/value"
cat >"$scratch/sysconfig" <<'EOF'
#!/bin/sh
test "$1" = spk_volume || exit 1
if [ "$#" = 2 ]; then
    printf '%s\n' "$2" >"$VOLUME_TEST/value"
    printf 'persist %s\n' "$2" >>"$VOLUME_TEST/writes"
fi
cat "$VOLUME_TEST/value"
EOF
cat >"$scratch/audio" <<'EOF'
#!/bin/sh
printf 'hardware %s\n' "$1" >>"$VOLUME_TEST/writes"
EOF
chmod 700 "$scratch/sysconfig" "$scratch/audio"
helper=$root/amr/pen-system-volume.sh
test "$(sh "$helper" get)" = 0
test ! -f "$scratch/writes"
printf '42\n' >"$scratch/value"
test "$(sh "$helper" toggle)" = 0
test "$(sh "$helper" toggle)" = 42
test "$(sh "$helper" set 35)" = 35
test "$(sh "$helper" toggle)" = 0
test "$(sh "$helper" get)" = 0
test "$(sh "$helper" toggle)" = 35
for value in -1 101 NaN '2;echo bad'; do
    if sh "$helper" set "$value"; then exit 1; fi
done
test "$(wc -l <"$scratch/writes")" = 10
grep -qx 'hardware --volume_set=35' "$scratch/writes"
grep -qx 'persist 0' "$scratch/writes"
export DENIAL_VOLUME_FIRMWARE=$root/build/libydhal_devices.so
export DENIAL_AMIXER_BIN=$scratch/mixer
cat >"$scratch/mixer" <<'EOF'
#!/bin/sh
printf 'mixer %s\n' "$*" >>"$VOLUME_TEST/writes"
EOF
chmod 700 "$scratch/mixer"
test "$(sh "$helper" set 35)" = 35
grep -qx 'mixer -c 0 cset numid=49 142,142' "$scratch/writes"
echo 'Native volume: read-only startup, mute, persistence and validation PASS'
