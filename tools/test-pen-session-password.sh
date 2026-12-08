#!/bin/sh
# Exercise the deployed ARM64 helpers using disposable state only.
set -eu
release=$1
lib=$release/runtime/system/usr/lib/aarch64-linux-gnu
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
export XDG_STATE_HOME=$dir DENIAL_PEN_SESSION_AUTH=1
run() {
    "$lib/ld-linux-aarch64.so.1" --library-path "$lib:$release/runtime/system/lib/aarch64-linux-gnu" "$release/deniald" "$@"
}
password() { printf '%s\n' "$@" | run --pen-session-password; }
pin() { printf '%s\n' "$@" | run --lock-pin; }
one=$(head -c 18 /dev/urandom | base64)
two=$(head -c 18 /dev/urandom | base64)
test "$(password status)" = unset
password set '' "$one" "$one"
test "$(password status)" = configured
if password set '' "$two" "$two"; then exit 1; fi
if password set "$one" "$two" mismatch; then exit 1; fi
password set "$one" "$two" "$two"
test "$(stat -c %a "$dir/denial/session-password")" = 600
pin set "$one" 195736 | grep -q authentication-failed
pin set "$two" 195736 | grep -q saved
pin check 195737 | grep -q wrong-pin
pin check 195736 | grep -q confirmed
if password clear "$two"; then exit 1; fi
pin clear "$two" | grep -q cleared
password clear "$two"
test "$(password status)" = unset
echo 'Isolated session password and PIN checks passed'
