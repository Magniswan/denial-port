import copy
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from server import resolve, verify_chain, store_report
import sqlite3
from profile_catalog import load_catalog, release_header


class CatalogTest(unittest.TestCase):
    def test_unknown_device_report_receipt(self):
        with tempfile.TemporaryDirectory() as tmp:
            db = Path(tmp) / "reports.sqlite3"
            data = {"launcher": ["0.1.33"], "arch": ["aarch64"], "kernel": ["unknown"],
                    "session": ["DENIAL_SESSION_RESTORED guardian=157"]}
            status, receipt = store_report(data, db)
            self.assertEqual(status, 201)
            connection = sqlite3.connect(db)
            try:
                row = connection.execute("SELECT payload FROM reports WHERE id=?", (receipt["id"],)).fetchone()
                self.assertEqual(json.loads(row[0]), data)
            finally:
                connection.close()
            with self.assertRaises(ValueError):
                store_report(dict(data, session=["x" * 300]), db)

    def test_parallel_profiles_and_immutable_versions(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            state = root / "state"
            mirrors = root / "mirrors.json"
            mirrors.write_text("[]")
            commands = []
            for name in ("alpha","beta","gamma"):
                manifest = root / (name + ".json")
                manifest.write_text(json.dumps(dict(profile=name, version="1.0.0", parts=[])))
                commands.append([sys.executable, str(Path(__file__).with_name("make-release.py")),
                                 str(manifest), str(mirrors), str(state)])
            workers = [subprocess.Popen(cmd, stdout=subprocess.DEVNULL) for cmd in commands]
            self.assertEqual([p.wait() for p in workers], [0,0,0])
            catalog = state / "catalog.json"
            entries = json.loads(catalog.read_bytes())
            self.assertEqual({e["block"]["profile"] for e in entries}, {"alpha","beta","gamma"})
            for entry in entries:
                verify_chain(entry, state / "blocks")
            sealed = catalog.read_bytes()
            (root / "beta.json").write_text(json.dumps(dict(profile="beta", version="1.0.0")))
            self.assertNotEqual(subprocess.run(commands[1], capture_output=True).returncode, 0)
            self.assertEqual(catalog.read_bytes(), sealed)

    def test_device_selection_and_ambiguity(self):
        profiles, apps = load_catalog()
        profile = release_header(profiles["rk3562-orange-v10"], apps)
        first = {"block":profile}
        second = {"block":dict(profile,compatible="vendor,another-board",kernel="6.1")}
        query = {k:[str(profile[k])] for k in ("arch","compatible","kernel","protocol")}
        self.assertEqual(resolve([second,first],query),(200,first))
        self.assertEqual(resolve([first,first],query)[0],409)
        query["compatible"]=["vendor,another-board"]
        self.assertEqual(resolve([first,second],query)[0],409)
        query["kernel"]=["6.1"]
        self.assertEqual(resolve([first,second],query),(200,second))

    def test_chain_and_tamper(self):
        with tempfile.TemporaryDirectory() as tmp:
            blocks=Path(tmp)
            parent="0"*64
            for sequence in (1,2):
                block=dict(profile="test",previous=parent,sequence=sequence)
                raw=json.dumps(block,sort_keys=True,separators=(",",":")).encode()
                parent=hashlib.sha256(raw).hexdigest()
                (blocks/(parent+".json")).write_bytes(raw)
            entry=dict(hash=parent,block=block)
            verify_chain(entry,blocks)
            bad=copy.deepcopy(entry)
            bad["block"]["sequence"]=1
            with self.assertRaises(ValueError):verify_chain(bad,blocks)
            (blocks/(block["previous"]+".json")).write_bytes(b"{}")
            with self.assertRaises(ValueError):verify_chain(entry,blocks)


if __name__=="__main__":
    unittest.main()
