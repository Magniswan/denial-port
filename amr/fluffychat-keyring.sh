#!/bin/sh
set -eu
umask 077
bin=${0%/*}
control=$XDG_RUNTIME_DIR/fluffychat-keyring
store=${XDG_DATA_HOME:-$HOME/.local/share}/fluffychat-keyring
mkdir -p "$control" "$store"
exec 8>"$control/start.lock"
flock 8
owner=$("$bin/gdbus" call --session --dest org.freedesktop.DBus \
    --object-path /org/freedesktop/DBus --method org.freedesktop.DBus.NameHasOwner org.freedesktop.secrets)
[ "$owner" != '(true,)' ] || exit 0
key=$store/unlock
if [ ! -s "$key" ]; then
    tmp=$(mktemp "$store/unlock.XXXXXX")
    trap 'rm -f "$tmp"' EXIT
    od -An -N32 -tx1 /dev/urandom | tr -d ' \n' >"$tmp"
    [ "$(wc -c <"$tmp")" -eq 64 ]
    ln "$tmp" "$key" || test -s "$key"
fi
# Keep secrets and the randomly generated unlock key in the user's persistent
# private data. Close the startup lock in daemon children before they detach.
"$bin/gnome-keyring-daemon" --unlock --components=secrets --control-directory="$control" <"$key" 8>&- >/dev/null
"$bin/gnome-keyring-daemon" --start --components=secrets --control-directory="$control" </dev/null 8>&- >/dev/null
"$bin/gdbus" call --session --dest org.freedesktop.secrets --object-path /org/freedesktop/secrets \
    --method org.freedesktop.Secret.Service.ReadAlias default | grep -q '/org/freedesktop/secrets/collection/'
