"""Run on Linux. Uses a temporary database, loopback and a host-only build."""
import fcntl
import json
import os
from pathlib import Path
import shutil
import sqlite3
import subprocess
import sys
import tempfile
import threading
import time
import unittest

import assist


class ServiceTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.db = self.root/"sessions.db"

    def test_rules(self):
        key = "a"*64
        with assist.transaction(self.db, 100) as db:
            reply = assist.device(db, dict(key=key, op="open"), 100)
            self.assertRegex(reply["code"], "^[0-9]{4}$")
            other = assist.device(db, dict(key="b"*64, op="open"), 100)
            self.assertNotEqual(reply["code"], other["code"])
            self.assertEqual(assist.device(db, dict(key="c"*64, op="poll"), 100)["state"], "closed")
            with self.assertRaises(assist.Invalid):
                assist.device(db, dict(key=key, op="pair"), 100)
            with self.assertRaises(assist.Invalid):
                assist.admin(db, "pair", reply["code"], "shell", 100)
            pair = assist.admin(db, "pair", reply["code"], "hardware", 100)
            self.assertIn("error", assist.admin(db, "pair", reply["code"], "hardware", 100))
            session = assist.device(db, dict(key=key, op="poll"), 100)
            request = dict(key=key, task="hardware", job=session["job"])
            with self.assertRaises(assist.Invalid):
                assist.device(db, dict(request, op="finish"), 100)
            with self.assertRaises(assist.Invalid):
                assist.device(db, dict(request, task="report", op="approve"), 100)
            assist.device(db, dict(request, op="approve"), 100)
            result = dict(exit=0, ms=20, output={"arch":["aarch64"]})
            for _ in range(2):
                assist.device(db, dict(request, op="finish", result=result), 100)
            self.assertEqual(len(assist.admin(db, "history", pair["id"], "", 100)), 3)
            for _ in range(7):
                self.assertIn("error", assist.admin(db, "pair", reply["code"], "report", 100))
            with self.assertRaises(assist.Invalid):
                assist.admin(db, "pair", other["code"], "report", 100)
        with assist.transaction(self.db, 400) as db:
            self.assertIn("error", assist.admin(db, "pair", other["code"], "report", 400))
        with assist.transaction(self.db, 1900) as db:
            self.assertEqual(assist.device(db, dict(key=key, op="poll"), 1900)["state"], "closed")
        with assist.transaction(self.db, 1900+90*86400) as db:
            self.assertFalse(assist.admin(db, "history", pair["id"], "", 1900+90*86400))

    def test_share_is_single_use_and_ephemeral(self):
        result = dict(exit=0, ms=7, output={"model":["fixture"]})
        with assist.transaction(self.db, 100) as db:
            a, b = [assist.device(db, dict(key=x*64,op="share",result=result),100) for x in ("a","b")]
            with self.assertRaises(assist.Invalid):
                assist.admin(db,"pair",a["code"],"logs",101)
            c = assist.device(db, dict(key="c"*64,op="share",result=result),100)
            assist.device(db,dict(key="c"*64,op="close"),101)
            self.assertFalse(assist.admin(db,"history",c["id"],"",101))
        with assist.transaction(self.db, 399) as db:
            self.assertEqual(assist.admin(db,"pair",a["code"],"report",399)["result"],result)
            self.assertIn("error",assist.admin(db,"pair",a["code"],"report",399))
        with assist.transaction(self.db, 400) as db:
            self.assertFalse(assist.admin(db,"history",b["id"],"",400))
            self.assertIn("error",assist.admin(db,"pair",b["code"],"report",400))

    def test_timed_reconnect_and_expiry(self):
        result = dict(exit=0, ms=7, output={"model":["fixture"]})
        with assist.transaction(self.db, 100) as db:
            with self.assertRaises(assist.Invalid):
                assist.device(db,dict(key="f"*64,op="timed-share",duration=-1,result=result),100)
            for i,duration in enumerate((900,3600,14400,43200,86400)):
                a = assist.device(db, dict(key=str(i)*64,op="timed-share",duration=duration,result=result),100)
                self.assertEqual(a["ttl"],duration)
            code=a["code"]
        with assist.transaction(self.db, 3700) as db:
            session = assist.admin(db,"connect",code,"report",3700)
            self.assertEqual(session["expires"],86500)
            assist.admin(db,"disconnect",code,"report",3700)
            self.assertEqual(assist.device(db,dict(key="4"*64,op="poll"),3700)["state"],"paused")
        with assist.transaction(self.db, 86499) as db:
            self.assertEqual(assist.admin(db,"connect",code,"report",86499)["expires"],86500)
        with assist.transaction(self.db, 86500) as db:
            self.assertIn("error",assist.admin(db,"connect",code,"report",86500))
            self.assertEqual(assist.device(db,dict(key="4"*64,op="poll"),86500)["state"],"closed")

    def test_cancel_unpaired(self):
        with assist.transaction(self.db, 100) as db:
            key = "d"*64
            assist.device(db, dict(key=key, op="open"), 100)
            self.assertEqual(assist.device(db, dict(key=key, op="close"), 101)["state"], "closed")
            self.assertEqual(db.execute("SELECT COUNT(*) FROM sessions").fetchone()[0], 0)

    def test_session_shell_permissions(self):
        result = dict(exit=0, ms=7, output={"model":["fixture"]})
        with assist.transaction(self.db, 100) as db:
            for key, caps in (("a"*64, []), ("b"*64, ["shell-v1"])):
                opened = assist.device(db, dict(key=key, op="timed-share", duration=900,
                                               capabilities=caps, result=result), 100)
                sid = assist.admin(db,"connect",opened["code"],"",100)["id"]
                if not caps:
                    with self.assertRaises(assist.Invalid):
                        assist.admin(db,"shell",sid,"echo test",100)
                    continue
                for command in ("", "x\ny", "echo \u202e", "x"*513):
                    with self.assertRaises(assist.Invalid):
                        assist.admin(db,"shell",sid,command,100)
                assist.admin(db,"shell",sid,"echo 测试; exit 7",100)
                pending=assist.device(db,dict(key=key,op="poll"),100)
                self.assertEqual(pending["command"],"echo 测试; exit 7")
                request=dict(key=key,task="shell",job=pending["job"],command=pending["command"])
                with self.assertRaises(assist.Invalid):
                    assist.device(db,dict(request,op="approve",command="echo altered"),100)
                assist.device(db,dict(request,op="approve"),100)
                with self.assertRaises(assist.Invalid):
                    assist.device(db,dict(request,op="approve"),100)
                assist.device(db,dict(request,op="finish",result=dict(exit=7,ms=8,output={"shell":["测试"]})),100)
                assist.admin(db,"shell",sid,"echo second",100)
                with self.assertRaises(assist.Invalid):
                    assist.device(db,dict(request,op="approve"),100)

    def test_migrate_old_database(self):
        with sqlite3.connect(self.db) as db:
            db.execute("CREATE TABLE sessions(id TEXT PRIMARY KEY,keyhash TEXT UNIQUE,code TEXT UNIQUE,state TEXT,expires INTEGER,seen INTEGER,task TEXT,job TEXT)")
            db.execute("INSERT INTO sessions VALUES('old','hash','0081','ready',1000,100,'report','job')")
        with assist.transaction(self.db,100) as db:
            old=db.execute("SELECT * FROM sessions WHERE id='old'").fetchone()
            self.assertEqual(old["shell"],0)
            self.assertEqual(old["command"],"")
            with self.assertRaises(assist.Invalid):
                assist.admin(db,"shell","old","id",100)

    def test_real_cli_and_device(self):
        repo = Path(__file__).resolve().parents[1]
        server = assist.Server(("127.0.0.1", 0), assist.Handler)
        server.db = self.db
        self.addCleanup(server.server_close)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.shutdown)
        origin = "http://127.0.0.1:"+str(server.server_port)
        device = self.root/"installed"
        assets = self.root/"assets"
        device.mkdir()
        assets.mkdir()
        (assets/"launcher-version").write_text("0.1.38")
        (assets/"install-profile.conf").write_text(f"DENIAL_INSTALL_ROOT={device}\n")
        (assets/"install-online.sh").write_text(f'#!/bin/sh\nexec /bin/bash "{repo}/amr/install-online.sh" "$@"\n')
        (device/"latest.log").write_text("failed token=privateValue 192.0.2.1\nunrelated text\n")
        src = self.root/"src"
        src.mkdir()
        for path in (repo/"amr/downloader").glob("*.go"):
            if not path.name.endswith("_test.go"):
                shutil.copyfile(path, src/path.name)
        main = src/"main.go"
        main.write_text(main.read_text().replace("https://cb.tesbin.top", origin))
        subprocess.run([os.environ.get("GO", "go"), "build", "-o", assets/"denial-fetch", "."],
                       check=True, cwd=src, env=dict(os.environ, GO111MODULE="off"))

        def run(mode, success=True):
            # Like Falcon, pass launch.lock on an arbitrary high descriptor.
            # Every subsequent action must still acquire it while assist runs.
            with (device/"launch.lock").open("w") as lock:
                fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                with os.fdopen(fcntl.fcntl(lock, fcntl.F_DUPFD, 71), "w") as inherited:
                    p = subprocess.run(["sh", repo/"amr/framework-launcher.sh", assets, device,
                                        "assist-"+mode, self.root/"legacy"], capture_output=True,
                                       pass_fds=(inherited.fileno(),), timeout=15)
            self.assertEqual(p.returncode == 0, success, (p.stdout, p.stderr))
            if success:
                details = (device/"manager-details.json").read_text()
                self.assertNotIn("Key", details)
                return json.loads(details)

        def cli(*args):
            return json.loads(subprocess.check_output([sys.executable, assist.__file__,
                                                       "--db", self.db, *args]))

        self.assertEqual(run("poll")["state"], "closed")
        run("local", False)
        opened = run("open-14400")
        run("allow-"+"0"*16, False)
        pair = cli("pair", opened["code"])
        sid = pair["id"]
        self.assertEqual(pair["state"], "ready")
        self.assertEqual(run("poll")["state"], "ready")
        self.assertIn("arch", pair["result"]["output"])
        self.assertNotIn("privateValue", json.dumps(pair))
        record = next((device/"assist").glob("audit-*-share.json"))
        self.assertEqual(json.loads(record.read_text())["result"], pair["result"])
        self.assertEqual([e["action"] for e in cli("history", sid)], ["duration", "share", "pair"])
        self.assertEqual(opened["ttl"], 14400)
        code = opened["code"]
        for _ in range(2):
            self.assertEqual(cli("disconnect", code)["state"],"paused")
            paused=run("poll")
            self.assertEqual((paused["state"],paused["code"]),("paused",code))
            connected=cli("connect",code)
            self.assertEqual(connected["expires"],pair["expires"])
            self.assertEqual(connected["result"],pair["result"])
            self.assertEqual(run("poll")["state"],"ready")
        for task in ("hardware", "report", "logs"):
            pair = cli("request", sid, task)
            # Session consent is sufficient: no per-job user action or open page.
            for _ in range(60):
                if cli("list")[0]["state"] == "ready":
                    break
                time.sleep(.15)
            else:
                self.fail(str(cli("history", sid))[:300])
            self.assertEqual(run("poll")["state"], "ready")
            result = cli("history", sid)[-1]["result"]
            self.assertEqual(result["exit"], 0)
            self.assertEqual("session" in result["output"], task != "hardware")
            self.assertEqual("arch" in result["output"], task != "logs")
            for private in ("privateValue", "192.0.2.1", "unrelated text"):
                self.assertNotIn(private, json.dumps(result))
            audit = device/"assist"
            local = list(audit.glob("audit-*-"+cli("history",sid)[-1]["job"]+".json"))
            self.assertEqual(json.loads(local[0].read_text())["result"], result)

        def wait_result():
            for _ in range(100):
                history=cli("history",sid)
                if history[-1]["action"]=="finish":
                    return history[-1]["result"]
                time.sleep(.1)
            self.fail(str(history)[-400:])

        for command, code, text in (("printf shell-ok; echo once >> count",0,"shell-ok"),
                                     ("printf second; exit 7",7,"second"),
                                     ("head -c 100000 /dev/zero | tr '\\000' x",0,"[output truncated]")):
            cli("shell",sid,command)
            result=wait_result()
            self.assertEqual(result["exit"],code)
            self.assertIn(text,"\n".join(result["output"]["shell"]))
        self.assertEqual((device/"count").read_text(),"once\n")
        # Simulate a lost finish acknowledgement after the local worker exited.
        with assist.transaction(self.db, int(time.time())) as db:
            db.execute("UPDATE sessions SET state='running' WHERE id=?", (sid,))
        for _ in range(2):
            interrupted = run("poll")
            self.assertEqual(interrupted["state"], "failed")
            self.assertNotIn("command", interrupted)
        cli("disconnect", opened["code"])
        cli("connect", opened["code"])
        self.assertEqual(run("poll")["state"], "ready")
        # Server-side disconnect must kill an active process group as well.
        cli("shell",sid,"touch started; sleep 8; touch should-not-exist")
        for _ in range(100):
            if (device/"started").exists(): break
            time.sleep(.1)
        self.assertTrue((device/"started").exists())
        self.assertEqual(run("poll")["state"], "sending")
        cli("disconnect",opened["code"])
        time.sleep(2)
        self.assertFalse((device/"should-not-exist").exists())
        cli("connect",opened["code"])
        cli("request", sid, "logs")
        self.assertEqual(run("close")["state"], "closed")
        self.assertFalse(cli("list"))
        self.assertFalse((device/"assist/ticket").exists())
        self.assertEqual(cli("history", sid)[-1]["action"], "close")
        opened = run("open-14400")
        sid = cli("pair", opened["code"])["id"]
        run("poll")
        cli("close", sid)
        self.assertEqual(run("poll")["state"], "closed")
        # Simulate a reboot by changing only the stored boot identity.
        run("open-14400")
        ticket = device/"assist/ticket"
        record = json.loads(ticket.read_bytes())
        record["Boot"] = "previous-boot"
        ticket.write_text(json.dumps(record))
        self.assertEqual(run("poll")["state"], "closed")
        self.assertFalse(ticket.exists())
        # Local revocation stops the running group without waiting for HTTP.
        opened=run("open-900")
        sid=cli("connect",opened["code"])["id"]
        cli("shell",sid,"touch local-started; sleep 8; touch local-escaped")
        for _ in range(100):
            if (device/"local-started").exists(): break
            time.sleep(.1)
        self.assertTrue((device/"local-started").exists())
        self.assertEqual(run("close")["state"],"closed")
        time.sleep(.5)
        self.assertFalse((device/"local-escaped").exists())
        # Service expiry also reaches the executing shell with no open page.
        opened=run("open-900")
        sid=cli("connect",opened["code"])["id"]
        cli("shell",sid,"touch expiry-started; sleep 8; touch expiry-escaped")
        for _ in range(100):
            if (device/"expiry-started").exists(): break
            time.sleep(.1)
        self.assertTrue((device/"expiry-started").exists())
        with assist.transaction(self.db,int(time.time())) as db:
            db.execute("UPDATE sessions SET expires=? WHERE id=?",(int(time.time()),sid))
        time.sleep(2)
        self.assertFalse((device/"expiry-escaped").exists())
        self.assertEqual(run("poll")["state"],"closed")
        # Closing remains local and immediate even when the server is down.
        run("open-14400")
        server.shutdown()
        server.server_close()
        run("poll", False)
        self.assertEqual(run("close")["state"], "revoking")
        self.assertFalse(ticket.exists())


if __name__ == "__main__":
    unittest.main()
