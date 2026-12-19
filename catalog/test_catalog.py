import copy
from contextlib import closing
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from check_device import check_device
from server import resolve, verify_chain, store_report
import sqlite3
from profile_catalog import load_catalog, release_header, device_files, validate_hardware


class CatalogTest(unittest.TestCase):
    def test_y02_excludes_orange_modules_and_matches_across_builds(self):
        profiles, apps = load_catalog()
        board = ["rockchip,rk3562-y02-v10", "rockchip,rk3562"]
        target = check_device(profiles, apps, "aarch64", "5.10.160", board, "rk3562-y02-v10")
        self.assertEqual(target["baseParts"], ["shared", "runtime", "desktop", "gpu-y02", "compositor", "shell-aot", "bluetooth-audio", "app-center", "desktop-tools", "device-session", "program"])
        self.assertNotIn("kernelBuild", release_header(target, apps))
        for build in ("#17 SMP test", "#18 SMP Tue Jul 28 18:14:54 CST 2026"):
            self.assertEqual(check_device(profiles, apps, "aarch64", "5.10.160", board,
                                          kernel_build=build), target)
        for field, value in (("profile", "fixture"), ("compatible", "vendor,fixture"), ("kernel", "5.10.161")):
            with self.assertRaises(ValueError):
                validate_hardware({**target, field: value})
        self.assertIn("gpu-orange", profiles["rk3562-orange-v10"]["baseParts"])
        for kernel, ids in [("5.10.160", board[1:]), ("5.10.160-x", board),
                            ("5.10.160", ["rockchip,rk3562-y02-v100"])]:
            with self.assertRaises(ValueError):
                check_device(profiles, apps, "aarch64", kernel, ids)

    def test_melon_session_is_opt_in(self):
        profiles, apps = load_catalog()
        board = "rockchip,rk3562-melon-v10"
        target = check_device(profiles, apps, "aarch64", "5.10.160",
                              [board, "rockchip,rk3562"], "rk3562-melon-v10")
        self.assertNotIn("stock-miniapp", target["apps"])
        with self.assertRaises(ValueError):
            check_device(profiles, apps, "aarch64", "5.10.160", [board + "0"])
        with tempfile.TemporaryDirectory() as temp:
            folder = Path(temp)
            for name in ("melon", "orange", "y02"):
                device_files(profiles["rk3562-" + name + "-v10"], folder)
                shell = (folder/"device-profile.sh").read_text()
                header = (folder/"device-profile.h").read_text()
                flag = int(name == "melon")
                for key in ("weston", "volumeKeys"):
                    self.assertIn(f'#define PEN_{key} "{flag}"', header)
                self.assertIn(f"pen_keepBluealsa={flag}", shell)
                self.assertIn("pen_orientation=" + ("90" if flag else "portrait"), shell)
        for field, value in (("orientation", "17"), ("touchName", "../event"),
                             ("weston", 1), ("customBluealsa", True), ("volume", "none")):
            bad = copy.deepcopy(profiles["rk3562-melon-v10"])
            bad["hardware"][field] = value
            with self.assertRaises(ValueError):
                validate_hardware(bad)

    def test_profile_generates_supervisor_and_shell_for_new_board(self):
        profiles, apps = load_catalog()
        board = copy.deepcopy(profiles["rk3562-y02-v10"])
        board.update(profile="fixture", compatible="vendor,fixture", kernelBuild="#9 SMP test")
        board["hardware"].update(home="fixture-keys", wifi="generic")
        with self.assertRaisesRegex(ValueError, "内核构建号不匹配"):
            check_device({"fixture": board}, apps, "aarch64", board["kernel"],
                         [board["compatible"]], kernel_build="#17")
        with tempfile.TemporaryDirectory() as folder:
            device_files(board, Path(folder))
            header = (Path(folder)/"device-profile.h").read_text()
            shell = (Path(folder)/"device-profile.sh").read_text()
            for name in ("fixture-keys", "vendor,fixture", "#9 SMP test"):
                self.assertIn(name, header)
                self.assertIn(name, shell)
            self.assertIn("pen_wifi=generic", shell)
            self.assertIn("pen_systemPower=0", shell)
            self.assertEqual(release_header(board, apps)["kernelBuild"], "#9 SMP test")
        for field, value in (("home", "../unexpected"), ("systemPower", "yes"),
                             ("gpu", "orange"), ("wifi", "other"), ("powerName", "$(x)")):
            bad = copy.deepcopy(board)
            bad["hardware"][field] = value
            with self.assertRaises(ValueError):
                validate_hardware(bad)
        del board["kernelBuild"]
        with self.assertRaises(ValueError):
            validate_hardware(board)

    def test_changelog_refresh_preserves_sealed_release(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            state = root / "state"
            manifest = root / "release.json"
            manifest.write_text(json.dumps(dict(profile="test", version="1.0.0", parts=[])))
            mirrors = root / "mirrors.json"
            mirrors.write_text("[]")
            notes = root / "changelog.json"
            changes = [dict(component="launcher", version="1.0.0", title="Update", text="New launcher features")]
            notes.write_text(json.dumps(changes))
            command = [sys.executable, str(Path(__file__).with_name("make-release.py")),
                       str(manifest), str(mirrors), str(state), "--catalog", str(root)]
            subprocess.run(command, check=True, capture_output=True)
            first = json.loads((state / "catalog.json").read_bytes())[0]
            self.assertEqual(first["changelog"], changes)
            changes[0]["text"] = "Updated explanation"
            notes.write_text(json.dumps(changes))
            subprocess.run(command, check=True, capture_output=True)
            second = json.loads((state / "catalog.json").read_bytes())[0]
            self.assertEqual(second["changelog"], changes)
            self.assertEqual((first["hash"], first["block"]), (second["hash"], second["block"]))
            sealed = (state / "catalog.json").read_bytes()
            changes[0]["text"] = "x" * 1201
            notes.write_text(json.dumps(changes))
            self.assertNotEqual(subprocess.run(command, capture_output=True).returncode, 0)
            self.assertEqual((state / "catalog.json").read_bytes(), sealed)

    def test_runtime_diagnostic_fields_and_legacy_reports(self):
        with tempfile.TemporaryDirectory() as tmp:
            db = Path(tmp) / "reports.sqlite3"
            base = {"launcher": ["0.1.34"], "arch": ["aarch64"], "kernel": ["5.10.160"]}
            data = dict(base, collector=["schema=2 phase=report"],
                        collection=["pulse_info status=missing_command"],
                        audio=["pulse_info Default Sink: denial_speaker"],
                        browser=["epiphany-egl.log EGL_BAD_ALLOC"],
                        gpu=["process=WebKitWebProces gpu_fd=/dev/mali0"],
                        snapshot=["current collector schema=2 phase=exit"],
                        current_audio=["pulse_cards Active Profile: a2dp-sink"],
                        current_gpu=["last_running process=deniald gpu_fd=/dev/mali0"],
                        previous_session=["DENIAL_SESSION_EXIT stage=compositor exit=139"])
            for report in (base, data):
                status, receipt = store_report(report, db)
                self.assertEqual(status, 201)
                with closing(sqlite3.connect(db)) as connection:
                    row = connection.execute("SELECT payload FROM reports WHERE id=?", (receipt["id"],)).fetchone()
                    self.assertEqual(json.loads(row[0]), report)
            for invalid in (dict(data, current_gpu=["x"] * 49),
                            dict(data, current_browser=["bad\nline"]),
                            dict(data, arbitrary_field=[])):
                with self.assertRaises(ValueError):
                    store_report(invalid, db)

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

    def test_check_device_with_board_and_soc(self):
        profiles, apps = load_catalog()
        board = dict(profiles["rk3562-orange-v10"], profile="alpha", compatible="vendor,alpha")
        local = {"alpha": board}
        identity = (board["arch"], board["kernel"], ["vendor,alpha", "vendor,soc"])
        self.assertEqual(check_device(local, apps, *identity, "alpha"), board)
        with self.assertRaisesRegex(ValueError, "beta.*alpha"):
            check_device(local, apps, *identity, "beta")
        with self.assertRaisesRegex(ValueError, "无匹配"):
            check_device(local, apps, board["arch"], "other", identity[2])
        local["generic"] = dict(board, profile="generic", compatible="vendor,soc")
        with self.assertRaisesRegex(ValueError, "alpha.*generic"):
            check_device(local, apps, *identity, "alpha")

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
