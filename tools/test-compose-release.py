"""Exercise the authoring CLI with two synthetic boards and a third-party app."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


def write(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value), encoding="utf-8")


class ComposeTest(unittest.TestCase):
    def test_two_boards_reuse_and_failures(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            catalog, base, out = root / "catalog", root / "base", root / "output"
            shutil.copytree(ROOT / "catalog/launcher-abis", catalog / "launcher-abis")
            app = {"part": "reader", "title": "Reader", "executable":"desktop-apps/opt/reader/reader"}
            write(catalog / "apps.json", [app])
            alpha = dict(profile="alpha", launcherAbi="falcon-aarch64-glibc", arch="aarch64",
                         kernel="5.test", compatible="test,alpha", protocol=1, version="1.0.0",
                         baseParts=["shared","runtime","alpha-gpu","program"], deviceParts=["alpha-gpu","program"], apps=[])
            beta = dict(alpha, profile="beta", compatible="test,beta", apps=["reader"],
                        baseParts=["shared","runtime","beta-gpu","program"], deviceParts=["beta-gpu","program"])
            for p in (alpha, beta):
                write(catalog / "profiles" / (p["profile"] + ".json"), p)
            base.mkdir()
            parts = []
            for name in ["shared","runtime","engine","alpha-gpu","program"]:
                blob = name.encode()
                digest = hashlib.sha256(blob).hexdigest()
                (base / (digest + ".tar.gz")).write_bytes(blob)
                part = dict(name=name, size=len(blob), hash=digest)
                if name == "engine":
                    part["component"] = True
                parts.append(part)
            source = dict(alpha, parts=parts)
            write(base / "release.json", source)
            for name, files in {"reader":[app["executable"], "desktop-apps/bin/denial-app-reader"],
                                "program":["run-denial.sh","prepare-device.sh","display-session"],
                                "beta-gpu":["gpu-runtime/driver"]}.items():
                for rel in files:
                    path = root / name / "tree" / rel
                    path.parent.mkdir(parents=True, exist_ok=True)
                    path.write_bytes(b"#!/bin/sh\nexit 0\n")
                    path.chmod(0o755)
            write(root / "reader/part.json", {"requires":["engine"]})

            def run(*names):
                args = [sys.executable, str(ROOT / "tools/compose-release.py"), "beta", str(base / "release.json"),
                        str(out), "--catalog", str(catalog)]
                for name in names:
                    args.extend(["--part", f"{name}={root/name}"])
                return subprocess.run(args, capture_output=True, text=True)

            self.assertNotEqual(run("reader","beta-gpu").returncode, 0)  # Orange/alpha program cannot slip in.
            self.assertFalse(out.exists())
            result = run("program","reader","beta-gpu")
            self.assertEqual(result.returncode, 0, result.stderr)
            manifest = json.loads((out / "release.json").read_bytes())
            by_name = {p["name"]:p for p in manifest["parts"]}
            self.assertEqual(set(by_name), {"shared","runtime","program","beta-gpu","reader","engine"})
            self.assertEqual(manifest["apps"], [app])
            self.assertEqual(manifest["compatible"], "test,beta")
            for p in parts[:3]:
                self.assertEqual(by_name[p["name"]], p)
            with tarfile.open(out / (by_name["reader"]["hash"] + ".tar.gz")) as archive:
                self.assertIn(("tree/" + app["executable"]).encode(), archive.extractfile("checksums").read())
                if os.name == "posix":
                    self.assertTrue(archive.getmember("tree/" + app["executable"]).mode & 0o111)
            self.assertEqual(run("program","reader","beta-gpu").returncode, 0)
            prior = (out / "release.json").read_bytes()
            write(root / "reader/part.json", {"requires":["absent"]})
            self.assertNotEqual(run("program","reader","beta-gpu").returncode, 0)
            self.assertEqual((out / "release.json").read_bytes(), prior)
            write(root / "reader/part.json", {"requires":["engine"]})
            write(base / "release.json", dict(source, arch="armv7l"))
            self.assertNotEqual(run("program","reader","beta-gpu").returncode, 0)
            write(base / "release.json", source)
            (base / (parts[1]["hash"] + ".tar.gz")).write_bytes(b"damaged")
            self.assertNotEqual(run("program","reader","beta-gpu").returncode, 0)


if __name__ == "__main__":
    unittest.main()
