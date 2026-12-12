#!/usr/bin/env python3
"""Single-operator remote assistance. Only the local CLI can create a task."""
import argparse
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
import re
import secrets
import sqlite3
import time
import unicodedata

TASKS = ("hardware", "logs", "report")
DB = "/var/lib/denial-assist/sessions.db"
PATH = "/denial/assist/v1"


class Invalid(Exception):
    pass


def require(ok):
    if not ok:
        raise Invalid()


@contextmanager
def transaction(path, now):
    db = sqlite3.connect(path, timeout=4)
    db.row_factory = sqlite3.Row
    try:
        db.execute("PRAGMA foreign_keys=ON")
        db.executescript("""
        CREATE TABLE IF NOT EXISTS sessions(
          id TEXT PRIMARY KEY, keyhash TEXT UNIQUE, code TEXT UNIQUE,
          state TEXT, expires INTEGER, seen INTEGER, task TEXT, job TEXT);
        CREATE TABLE IF NOT EXISTS events(
          session TEXT REFERENCES sessions(id) ON DELETE CASCADE,
          at INTEGER, actor TEXT, action TEXT, task TEXT, job TEXT, result TEXT);
        CREATE INDEX IF NOT EXISTS history ON events(session);
        CREATE INDEX IF NOT EXISTS expiry ON sessions(expires);
        CREATE TABLE IF NOT EXISTS attempts(at INTEGER);
        """)
        columns = {r[1] for r in db.execute("PRAGMA table_info(sessions)")}
        for name, definition in (("shell", "INTEGER NOT NULL DEFAULT 0"), ("command", "TEXT NOT NULL DEFAULT ''")):
            if name not in columns:
                db.execute(f"ALTER TABLE sessions ADD COLUMN {name} {definition}")
        db.execute("BEGIN IMMEDIATE")
        db.execute("DELETE FROM attempts WHERE at<=?", (now-60,))
        db.execute("DELETE FROM sessions WHERE expires<=?", (now-90*86400,))
        db.execute("DELETE FROM sessions WHERE state='waiting' AND expires<=?", (now,))
        db.execute("""INSERT INTO events
                      SELECT id,expires,'system','expired',task,job,NULL FROM sessions
                      WHERE state!='closed' AND expires<=?""", (now,))
        db.execute("""UPDATE sessions SET state='closed',code=NULL,keyhash=NULL
                      WHERE state!='closed' AND expires<=?""", (now,))
        yield db
        db.commit()
    finally:
        db.close()


def event(db, s, now, actor, action, result=None):
    db.execute("INSERT INTO events VALUES(?,?,?,?,?,?,?)",
               (s["id"], now, actor, action, s["task"], s["job"], result))


def admin(db, op, target, task, now):
    command = ""
    if op == "shell":
        command = task
        require(valid_command(command))
        task, op = "shell", "request"
    if op == "list":
        return [dict(r) for r in db.execute(
            "SELECT id,state,task,seen,expires FROM sessions WHERE state NOT IN ('closed','waiting')")]
    if op == "history":
        return [{**dict(r), "result": json.loads(r["result"]) if r["result"] else None}
                for r in db.execute("SELECT * FROM events WHERE session=? ORDER BY rowid", (target,))]
    if op in ("pair", "connect", "disconnect"):
        require(re.fullmatch("[0-9]{4}", target))
        require(db.execute("SELECT count(*) FROM attempts").fetchone()[0] < 8)
        s = db.execute("SELECT * FROM sessions WHERE code=? AND state!='closed'", (target,)).fetchone()
        if not s:
            db.execute("INSERT INTO attempts VALUES(?)", (now,))
            return {"error": "配对码无效或已失效"}
        if op == "disconnect":
            require(s["state"] != "waiting")
            # Cancel pending requests. Keep the original code and hard deadline.
            db.execute("UPDATE sessions SET state='paused',task='report',job=id WHERE id=?", (s["id"],))
            if s["state"] != "paused":
                event(db, s, now, "owner", "disconnect")
            return {"id": s["id"], "state":"paused", "expires":s["expires"]}
        if op == "connect":
            task = "report"
        op = "pair"
    else:
        s = db.execute("SELECT * FROM sessions WHERE id=? AND state NOT IN ('waiting','closed')",
                       (target,)).fetchone()
        require(s)
    if op == "close":
        db.execute("UPDATE sessions SET state='closed', code=NULL, keyhash=NULL, expires=? WHERE id=?", (now, s["id"]))
        event(db, s, now, "owner", "close")
        return {"closed": s["id"]}
    require((task in TASKS or task == "shell" and s["shell"] and command) and
            (op == "pair" and task != "shell" or op == "request" and s["state"] == "ready"))
    if op == "pair":
        shared = db.execute("SELECT result FROM events WHERE session=? AND action='share'",
                            (s["id"],)).fetchone()
        if shared:
            # Consume exactly the snapshot voluntarily shared before the code
            # appeared. Pairing cannot trigger a new collection on the device.
            require(task == "report")
            if db.execute("SELECT 1 FROM events WHERE session=? AND action='duration'", (s["id"],)).fetchone():
                if s["state"] in ("waiting", "paused"):
                    db.execute("UPDATE sessions SET state='ready',task='report',job=id WHERE id=?", (s["id"],))
                connected = db.execute("SELECT * FROM sessions WHERE id=?", (s["id"],)).fetchone()
                event(db, connected, now, "owner", "pair" if s["state"]=="waiting" else "reconnect")
                return {"id": s["id"], "state": connected["state"], "expires":s["expires"],
                        "task":"report", "result":json.loads(shared["result"])}
            db.execute("UPDATE sessions SET code=NULL,state='ready',expires=?,task='report',job=id WHERE id=?",
                       (now+1800, s["id"]))
            s = db.execute("SELECT * FROM sessions WHERE id=?", (s["id"],)).fetchone()
            event(db, s, now, "owner", "pair")
            return {"id": s["id"], "task": "report", "state": "ready", "result": json.loads(shared["result"])}
    require(s["seen"] >= now-60)
    job = secrets.token_hex(8)
    db.execute("UPDATE sessions SET code=?,state='pending',task=?,job=?,command=? WHERE id=?",
               (None if op == "pair" else s["code"], task, job, command, s["id"]))
    s = db.execute("SELECT * FROM sessions WHERE id=?", (s["id"],)).fetchone()
    event(db, s, now, "owner", op, json.dumps({"command": command}) if command else None)
    return {"id": s["id"], "task": task, "verify": job[:6], "state": "pending"}


def valid_command(command):
    return (isinstance(command, str) and 0 < len(command) <= 512 and command.strip() and
            all(not unicodedata.category(c).startswith("C") and c not in "\u2028\u2029" for c in command))


def validated_result(body, shell=False):
    result = body.get("result")
    require(isinstance(result, dict) and type(result.get("exit")) is int and
            0 <= result["exit"] <= (255 if shell else 1))
    require(type(result.get("ms")) is int and 0 <= result["ms"] <= 120000)
    data = result.get("output")
    require(isinstance(data, dict) and len(data) <= 100)
    for field, lines in data.items():
        require(re.fullmatch("[a-zA-Z0-9_]{1,64}", field) and isinstance(lines, list)
                and len(lines) <= 48 and all(isinstance(x, str) and len(x) <= 256 for x in lines))
    require(set(result) == {"exit", "ms", "output"})
    return result


def device(db, body, now):
    require(isinstance(body, dict))
    key = body.get("key")
    require(isinstance(key, str) and re.fullmatch("[0-9a-f]{64}", key))
    digest = hashlib.sha256(key.encode()).hexdigest()
    op = body.get("op")
    s = db.execute("SELECT * FROM sessions WHERE keyhash=?", (digest,)).fetchone()
    if op in ("open", "share", "timed-share"):
        duration = 300
        if op == "timed-share":
            duration = body.get("duration")
            require(type(duration) is int and duration in (900, 3600, 14400, 43200, 86400))
        require(not s)
        used = {r[0] for r in db.execute("SELECT code FROM sessions WHERE code IS NOT NULL")}
        require(len(used) < 500)
        code = secrets.choice([f"{i:04}" for i in range(10000) if f"{i:04}" not in used])
        sid = secrets.token_hex(8)
        db.execute("INSERT INTO sessions(id,keyhash,code,state,expires,seen,task,job) VALUES(?,?,?,'waiting',?,?,'','')",
                   (sid, digest, code, now+duration, now))
        if op == "timed-share" and body.get("capabilities") == ["shell-v1"]:
            db.execute("UPDATE sessions SET shell=1 WHERE id=?", (sid,))
        if op == "timed-share":
            db.execute("INSERT INTO events VALUES(?,?,?,?,?,?,?)",
                       (sid, now, "device", "duration", "report", sid,
                        json.dumps({"seconds":duration, "shell":body.get("capabilities") == ["shell-v1"]})))
        if op in ("share", "timed-share"):
            result = validated_result(body)
            # Waiting sessions and their events are removed together on expiry/cancel.
            db.execute("INSERT INTO events VALUES(?,?,?,?,?,?,?)",
                       (sid, now, "device", "share", "report", sid, json.dumps(result, ensure_ascii=True)))
        return dict(id=sid, code=code, state="waiting", ttl=duration,
                    shell=op == "timed-share" and body.get("capabilities") == ["shell-v1"])
    if not s:
        return {"state": "closed"}
    sid = s["id"]
    if op == "close":
        if s["state"] == "waiting":
            # Unpaired public traffic must never create long-lived audit rows.
            db.execute("DELETE FROM sessions WHERE id=?", (sid,))
            return {"state": "closed"}
        event(db, s, now, "device", "close")
        db.execute("UPDATE sessions SET state='closed',code=NULL,keyhash=NULL,expires=? WHERE id=?", (now, sid))
        return {"state": "closed"}
    if op in ("approve", "finish"):
        require(s["job"] and body.get("job") == s["job"] and body.get("task") == s["task"])
        if s["task"] == "shell":
            require(body.get("command") == s["command"])
        if op == "approve":
            if s["task"] == "shell":
                require(s["state"] == "pending")  # execution grants are never replayable
            require(s["state"] in ("pending", "running"))
            if s["state"] == "pending":
                event(db, s, now, "device", "approve")
                first = db.execute("SELECT count(*) FROM events WHERE session=? AND action IN ('approve','share')",
                                   (sid,)).fetchone()[0] == 1
                db.execute("UPDATE sessions SET state='running',expires=? WHERE id=?",
                           (now+1800 if first else s["expires"], sid))
        elif s["state"] == "running":
            result = validated_result(body, shell=s["task"] == "shell")
            event(db, s, now, "device", "finish", json.dumps(result, ensure_ascii=True))
            db.execute("UPDATE sessions SET state='ready' WHERE id=?", (sid,))
        else:
            require(s["state"] == "ready")  # retry after lost acknowledgement
    else:
        require(op == "poll")
    db.execute("UPDATE sessions SET seen=? WHERE id=?", (now, sid))
    s = db.execute("SELECT * FROM sessions WHERE id=?", (sid,)).fetchone()
    return dict(id=sid, code=s["code"] or "", task=s["task"], job=s["job"],
                state=s["state"], ttl=s["expires"]-now,
                command=s["command"] if s["task"] == "shell" else "", shell=bool(s["shell"]))


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass  # No request headers, codes or bodies in access logs.

    def do_POST(self):
        try:
            size = int(self.headers.get("Content-Length", "0"))
            require(self.path == PATH and 0 < size <= 35000)
            body = json.loads(self.rfile.read(size))
            now = int(time.time())
            with transaction(self.server.db, now) as db:
                reply = device(db, body, now)
            status = 200
        except (Invalid, ValueError, RecursionError):
            reply, status = {}, 400
        except sqlite3.Error:
            reply, status = {}, 503
        raw = json.dumps(reply).encode()
        self.send_response(status)
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)


class Server(HTTPServer):
    def get_request(self):
        sock, addr = super().get_request()
        sock.settimeout(5)
        return sock, addr

    def service_actions(self):
        if time.monotonic() >= getattr(self, "cleanup", 0):
            self.cleanup = time.monotonic()+60
            with transaction(self.db, int(time.time())):
                pass


if __name__ == "__main__":
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument("--db", default=DB)
    sub = parser.add_subparsers(dest="op", required=True)
    for op in ("serve", "list", "pair", "connect", "disconnect", "request", "shell", "history", "close"):
        cmd = sub.add_parser(op)
        if op not in ("list", "serve"):
            cmd.add_argument("target", metavar="CODE" if op in ("pair","connect","disconnect") else "ID")
        if op in ("pair", "request"):
            cmd.add_argument("task", choices=TASKS, nargs="?", default="report")
        if op == "shell":
            cmd.add_argument("task", metavar="COMMAND")
    args = parser.parse_args()
    if args.op == "serve":
        with Server(("127.0.0.1", 19176), Handler) as server:
            server.db = args.db
            server.serve_forever()
    else:
        now = int(time.time())
        try:
            with transaction(args.db, now) as db:
                reply = admin(db, args.op, getattr(args, "target", ""), getattr(args, "task", ""), now)
            print(json.dumps(reply, ensure_ascii=True, indent=2))
            if isinstance(reply, dict) and "error" in reply:
                raise SystemExit(1)
        except Invalid:
            parser.error("请求无效、已过期、繁忙或尝试过于频繁")
