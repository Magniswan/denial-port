#!/bin/sh
# Runs inside the session so the server address and cookie always match.
volume_step() (
    export LC_ALL=C
    sinks=$(timeout -k 1 2 pactl list short sinks) || exit 1
    sink=$(printf '%s\n' "$sinks" | awk '$NF == "RUNNING" {print $2; exit}')
    if [ -z "$sink" ]; then
        sink=$(timeout -k 1 2 pactl info | sed -n 's/^Default Sink: //p')
    fi
    [ -n "$sink" ] || exit 1
    level=$(timeout -k 1 2 pactl list sinks | awk -v name="$sink" '
        $1 == "Name:" { found = ($2 == name) }
        found && $1 == "Volume:" && match($0, /[0-9]+%/) {
            print substr($0, RSTART, RLENGTH - 1); exit
        }')
    case "$level" in ''|*[!0-9]*) exit 1 ;; esac
    case "$1" in
        +) next=$((level + 5)) ;;
        -) next=$((level - 5)) ;;
        *) exit 1 ;;
    esac
    [ "$next" -ge 0 ] || next=0
    [ "$next" -le 100 ] || next=100
    [ "$next" != "$level" ] || exit 0
    timeout -k 1 2 pactl set-sink-volume "$sink" "$next%" || exit 1
    if [ "$sink" = denial_speaker ]; then
        printf '%s\n' "$next" >"$volume_fifo.next" && mv "$volume_fifo.next" "$volume_fifo.last"
    fi
)

start_volume_keys() {
    volume_fifo=${DENIAL_SESSION_RELEASED%/*}/volume
    mkfifo -m 600 "$volume_fifo" || return 1
    (
        trap - EXIT TERM INT
        while IFS= read -r step; do
            volume_step "$step" || echo 'DENIAL_VOLUME sink unavailable' >&2
        done
    ) <>"$volume_fifo" &
    volume_worker=$!
}

stop_volume_keys() {
    kill "$volume_worker" 2>/dev/null || :
    wait "$volume_worker" 2>/dev/null || :
    volume_worker=
    if [ -f "$volume_fifo.last" ] && [ -n "${DENIAL_PEN_VOLUME_HELPER:-}" ]; then
        "$DENIAL_PEN_VOLUME_HELPER" set "$(cat "$volume_fifo.last")" >/dev/null || :
    fi
    rm -f "$volume_fifo" "$volume_fifo.next" "$volume_fifo.last"
}
