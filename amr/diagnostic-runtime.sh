#!/bin/sh

diagnostic_stage() {
    export DENIAL_DIAGNOSTIC_STAGE=$1
    printf 'DENIAL_STAGE stage=%s\n' "$1"
}

diagnostic_snapshot() {
    if [ -x "${DENIAL_DIAGNOSTIC_HELPER:-}" ]; then
        "$DENIAL_DIAGNOSTIC_HELPER" snapshot "$state" "$1" ||
            printf 'DENIAL_DIAGNOSTIC phase=%s status=failed\n' "$1" >&2
    else
        echo 'DENIAL_DIAGNOSTIC status=missing_helper update_installer=required' >&2
    fi
}

diagnostic_watch() {
    [ -x "${DENIAL_DIAGNOSTIC_HELPER:-}" ] || return 0
    (
        trap - EXIT
        diagnostic_child=
        trap '[ -z "$diagnostic_child" ] || kill "$diagnostic_child" 2>/dev/null; wait; exit 0' TERM INT
        interval=5
        while :; do
            sleep "$interval" &
            diagnostic_child=$!
            wait "$diagnostic_child" || exit 0
            diagnostic_snapshot running &
            diagnostic_child=$!
            wait "$diagnostic_child" || exit 0
            interval=30
        done
    ) &
    diagnostic_worker=$!
}

diagnostic_finish() {
    diagnostic_status=$?
    trap - EXIT
    trap '' TERM INT
    if [ -n "${diagnostic_worker:-}" ]; then
        kill "$diagnostic_worker" 2>/dev/null || :
        wait "$diagnostic_worker" 2>/dev/null || :
    fi
    export DENIAL_DIAGNOSTIC_EXIT=$diagnostic_status
    printf 'DENIAL_SESSION_EXIT stage=%s exit=%s\n' "$DENIAL_DIAGNOSTIC_STAGE" "$diagnostic_status"
    diagnostic_snapshot exit
    if command -v cleanup_session >/dev/null 2>&1; then
        cleanup_session || :
    fi
    exit "$diagnostic_status"
}

export DENIAL_DIAGNOSTIC_SESSION=${DENIAL_DIAGNOSTIC_SESSION:-$(date -u +%Y%m%dT%H%M%SZ)-$$}
diagnostic_stage validation
trap diagnostic_finish EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
diagnostic_snapshot startup
