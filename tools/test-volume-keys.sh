#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH=$tmp:$PATH MOCK=$tmp DENIAL_SESSION_RELEASED=$tmp/released
export DENIAL_PEN_VOLUME_HELPER=$tmp/firmware
cat >"$tmp/pactl" <<'EOF'
#!/bin/sh
case "$*" in
    "list short sinks") printf '1 denial_speaker x sample 44100Hz IDLE\n2 %s x sample 48000Hz RUNNING\n' "$(cat "$MOCK/name")" ;;
    "list sinks") printf 'Name: %s\n Volume: mono: 123 / %s%% / 0 dB\n' "$(cat "$MOCK/name")" "$(cat "$MOCK/level")" ;;
    "set-sink-volume "*) test "$2" = "$(cat "$MOCK/name")" || exit 1
        echo "${3%?}" >"$MOCK/level"
        echo "$2 $3" >>"$MOCK/events" ;;
    *) exit 1 ;;
esac
EOF
printf '#!/bin/sh\necho "$*" >>"$MOCK/saved"\n' >"$tmp/firmware"
chmod +x "$tmp/firmware" "$tmp/pactl"
. "$root/amr/pen-volume-keys.sh"
echo denial_speaker >"$tmp/name"
echo 8 >"$tmp/level"
start_volume_keys
printf '%s\n' - - >"$volume_fifo"
for i in $(seq 100); do
    [ -f "$volume_fifo.last" ] && [ "$(cat "$volume_fifo.last")" = 0 ] && break
    sleep 0.02
done
test "$(cat "$tmp/level")" = 0
test ! -e "$tmp/saved"
echo bluez_output >"$tmp/name"
echo 98 >"$tmp/level"
volume_step +
test "$(cat "$tmp/level")" = 100
stop_volume_keys
test "$(cat "$tmp/saved")" = 'set 0'
test "$(wc -l <"$tmp/events")" = 3
echo 'Volume keys: rapid presses, mute, Bluetooth isolation and exit persistence PASS'
