"""Exercise the shipping server and CLI with synthetic data on loopback only."""
import json
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import threading
import urllib.request

import assist


def smoke():
    with tempfile.TemporaryDirectory() as folder, assist.Server(("127.0.0.1", 0), assist.Handler) as srv:
        srv.db = str(Path(folder)/"sessions.db")
        threading.Thread(target=srv.serve_forever, daemon=True).start()
        key = secrets.token_hex(32)

        def cli(*args):
            return json.loads(subprocess.check_output(
                [sys.executable, "-IB", assist.__file__, "--db", srv.db, *args]))

        def call(op, **data):
            url = f"http://127.0.0.1:{srv.server_port}"+assist.PATH
            req = urllib.request.Request(url, json.dumps(dict(op=op, key=key, **data)).encode(),
                                         {"Content-Type": "application/json"})
            with urllib.request.urlopen(req, timeout=4) as response:
                return json.load(response)
        try:
            sid = cli("pair", call("open")["code"], "report")["id"]
            state = call("poll")
            assert state["state"] == "pending" and state["id"] == sid
            task = dict(task=state["task"], job=state["job"])
            assert call("approve", **task)["state"] == "running"
            result = dict(exit=0, ms=2, output={"model": ["fixture"]})
            assert call("finish", result=result, **task)["state"] == "ready"
            assert cli("history", sid)[-1]["result"] == result
            cli("close", sid)
            assert call("poll")["state"] == "closed"
            assert not cli("list")
            print("PASS: loopback HTTP, single-owner CLI, approval, audit, revocation")
        finally:
            srv.shutdown()


if __name__ == "__main__":
    smoke()
