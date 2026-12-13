#!/bin/sh
set -eu
umask 077
exec 2>&1
kit=$(CDPATH= cd -- "$(dirname "$0")" && pwd -P)
root=$(sed -n 's/^DENIAL_INSTALL_ROOT=//p' "$kit/install-profile.conf")
test -n "$root" && test "$(cd "$root" && pwd -P)" = "$root"
mode=${1:-}
id=${2:-}
case "$mode" in
    list|refresh) test "$#" -eq 1 ;;
    install|update|remove|open)
        test "$#" -eq 2
        case "$id" in ''|[!a-z0-9]*|*[!a-z0-9.-]*) echo '无效的应用 ID'; exit 2 ;; esac ;;
    *) exit 2 ;;
esac
selected_release() {
    path=$(readlink -f "$root/current") || return 1
    case "$path" in "$root"/releases/*) printf '%s\n' "$path" ;; *) return 1 ;; esac
}
release=$(selected_release) || { echo '找不到已安装的桌面'; exit 1; }
unset LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT
export DENIAL_CENTER_LIST=1
case "$mode" in
    list) exec "$kit/install-online.sh" "$kit" "$root" apps "$root" ;;
    refresh) exec "$kit/install-online.sh" "$kit" "$root" apps "$root" refresh ;;
    open)
        # The catalog ID must map to an executable in this installed release.
        executable=$("$kit/denial-fetch" app-path "$release/catalog.json" "$id") || exit 1
        desktop=$release/desktop-apps
        entry=$id.desktop
        command=$desktop/bin/denial-app-$id
        if [ ! -x "$command" ]; then
            case "$id" in
                piliplus) command=$XDG_RUNTIME_DIR/denial-bin/piliplus ;;
                localsend) command=$XDG_RUNTIME_DIR/denial-bin/localsend_app; entry=localsend_app.desktop ;;
                yeteasemusic) command=$XDG_RUNTIME_DIR/denial-bin/yetease-music; entry=io.github.gloridust.YetEaseMusic.desktop ;;
                *) command=$executable ;;
            esac
        fi
        test -x "$command" || { echo '应用启动入口缺失'; exit 1; }
        # Let the compositor supply its private Wayland socket and activation context.
        printf 'DENIAL_OPEN\t%s\t%s\n' "$entry" "$command"
        exit 0 ;;
esac
# install selects the requested app and refreshes existing packages by hash.
if [ "$mode" = update ]; then mode=install; fi
"$kit/install-online.sh" "$kit" "$root" "$mode" "$root" "$id"
printf 'DENIAL_TASK sync - 0 0 0 0 0 0\n'
exec 8>"$root/install.lock"
flock 8
release=$(selected_release)
. "$kit/../desktop-runtime.sh"
sync_catalog_app_entries "$release/desktop-apps" "$XDG_RUNTIME_DIR/denial-bin"

# Return the committed state under the same lock. Older clients still request list.
catalog=$release/catalog.json
if [ -f "$root/browse-catalog.json" ] && "$kit/denial-fetch" match "$root/browse-catalog.json" >/dev/null 2>&1; then
    catalog=$root/browse-catalog.json
fi
if rows=$("$kit/denial-fetch" center-apps "$catalog" "$release" ""); then
    printf 'DENIAL_APPS %s\n' "$rows"
fi
