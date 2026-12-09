"""Exercise the session diagnostic traps with disposable helpers and state."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix="denial-diagnostic-") as tmp:
    folder = Path(tmp)
    helper = folder / "helper"
    helper.write_text('''#!/bin/sh
test ! -e "$2/cleaned" || exit 1
printf '%s %s %s\\n' "$3" "$DENIAL_DIAGNOSTIC_STAGE" "${DENIAL_DIAGNOSTIC_EXIT:-}" >>"$2/captures"
''')
    helper.chmod(0o755)
    driver = folder / "driver.sh"
    driver.write_text('''#!/bin/bash
set -eu
state=$1
export DENIAL_DIAGNOSTIC_HELPER=$2
. "$3"
cleanup_session() { touch "$state/cleaned"; }
diagnostic_stage compositor
diagnostic_watch
case "$4" in
    failure) exit 23 ;;
    signal) kill -TERM $$ ;;
    normal) exit 0 ;;
esac
''')
    for mode, expected in (("normal", 0), ("failure", 23), ("signal", 143)):
        state = folder / (mode + " state")
        state.mkdir()
        result = subprocess.run(["bash", str(driver), str(state), str(helper),
                                 str(root / "amr/diagnostic-runtime.sh"), mode],
                                capture_output=True, text=True, timeout=8)
        assert result.returncode == expected, (mode, result)
        lines = (state / "captures").read_text().splitlines()
        assert lines == ["startup validation ", f"exit compositor {expected}"], lines
        assert (state / "cleaned").is_file()
        assert f"DENIAL_SESSION_EXIT stage=compositor exit={expected}" in result.stdout
print("Session startup, normal/failing/signal exit, capture-before-cleanup and worker shutdown passed")
