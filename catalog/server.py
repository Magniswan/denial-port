"""Resolve a Denial release against an immutable, operator-published catalog."""
import hashlib
import json
import re
import os
import secrets
import sqlite3
from contextlib import closing
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

CATALOG = Path(os.environ.get("DENIAL_CATALOG", "/var/lib/denial-catalog/catalog.json"))
REPORT_DB = Path(os.environ.get("DENIAL_REPORT_DB", "/var/lib/denial-reports/reports.sqlite3"))
REPORT_FIELDS = {"launcher", "arch", "kernel", "compatible", "model", "framework",
                 "display", "input", "session", "installer", "devices", "drivers", "firmware",
                 "collector", "collection", "browser", "audio", "gpu", "snapshot"}
REPORT_FIELDS.update(f"{source}_{field}" for source in ("current", "previous")
                     for field in ("session", "browser", "audio", "gpu", "collection"))


def store_report(data, database):
    if (not isinstance(data, dict) or not {"launcher", "arch", "kernel"} <= data.keys()
            or data.keys() - REPORT_FIELDS):
        raise ValueError("invalid fields")
    for values in data.values():
        if (not isinstance(values, list) or len(values) > 48
                or any(not isinstance(v, str) or len(v) > 256 or not all(c.isprintable() for c in v) for v in values)):
            raise ValueError("invalid values")
    receipt = secrets.token_hex(8)
    now = int(time.time())
    with closing(sqlite3.connect(database)) as db, db:
        db.execute("CREATE TABLE IF NOT EXISTS reports(id TEXT PRIMARY KEY, created INTEGER, payload TEXT NOT NULL)")
        db.execute("DELETE FROM reports WHERE created < ?", (now - 30 * 86400,))
        if db.execute("SELECT COUNT(*) FROM reports").fetchone()[0] >= 5000:
            return 429, {"error": "诊断记录暂已满"}
        db.execute("INSERT INTO reports VALUES(?,?,?)", (receipt, now, json.dumps(data, ensure_ascii=False)))
    return 201, {"id": receipt}


def resolve(profiles, query):
    matches = [p for p in profiles if p["block"]["arch"] == query.get("arch", [None])[0]
               and p["block"]["kernel"] == query.get("kernel", [None])[0]
               and p["block"]["compatible"] in query.get("compatible", [])
               and str(p["block"]["protocol"]) == query.get("protocol", [None])[0]]
    if len(matches) != 1:
        return 409, {"error": "设备或安装协议没有匹配的已发布版本"}
    return 200, matches[0]


def verify_chain(entry, blocks):
    head = entry["hash"]
    block = entry["block"]
    profile = block["profile"]
    sequence = block["sequence"]
    if not isinstance(sequence, int) or sequence < 1:
        raise ValueError("bad sequence")
    while sequence:
        encoded = json.dumps(block, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()
        if not re.fullmatch("[0-9a-f]{64}", head) or hashlib.sha256(encoded).hexdigest() != head:
            raise ValueError("bad block digest")
        if (blocks / (head + ".json")).read_bytes() != encoded or block["profile"] != profile or block["sequence"] != sequence:
            raise ValueError("inconsistent local release history")
        head = block["previous"]
        sequence -= 1
        if sequence:
            if not re.fullmatch("[0-9a-f]{64}", head):
                raise ValueError("bad parent")
            block = json.loads((blocks / (head + ".json")).read_bytes())
    if head != "0" * 64:
        raise ValueError("bad genesis")


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        if self.path != "/denial/v1/reports":
            self.send_error(404)
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            if not 0 < length <= 32768:
                self.send_error(413)
                return
            if self.headers.get_content_type() != "application/json":
                self.send_error(415)
                return
            status, data = store_report(json.loads(self.rfile.read(length)), REPORT_DB)
        except (ValueError, RecursionError):
            status, data = 400, {"error": "无效诊断报告"}
        except sqlite3.Error:
            status, data = 503, {"error": "诊断存储暂不可用"}
        self.reply(status, data)

    def do_GET(self):
        url = urlsplit(self.path)
        if url.path != "/denial/v1/resolve" or len(self.path) > 4096:
            self.send_error(404)
            return
        try:
            status, data = resolve(self.server.profiles, parse_qs(url.query, max_num_fields=64))
        except ValueError:
            status, data = 400, {"error": "无效查询或清单"}
        except OSError:
            status, data = 503, {"error": "清单暂不可用"}
        self.reply(status, data)

    def reply(self, status, data):
        payload = json.dumps(data, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(payload)


if __name__ == "__main__":
    profiles = json.loads(CATALOG.read_bytes())
    for entry in profiles:
        verify_chain(entry, Path(os.environ.get("DENIAL_BLOCKS", "/var/www/denial-distribution/blocks")))
    httpd = ThreadingHTTPServer(("127.0.0.1", 18643), Handler)
    httpd.profiles = profiles
    httpd.serve_forever()
