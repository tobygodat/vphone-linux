"""Run the headless CLI with real overlays and a stub QEMU, without an Apple device."""
import json
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import tarfile
import tempfile
import time
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[1]


class Runner(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.vm = self.home / "a phone's data"
        self.golden = self.vm / "saves" / "ready"
        self.golden.mkdir(parents=True)
        self.out = self.home / "results"
        self.qemu = self.home / "qemu-system-aarch64"
        shutil.copyfile(ROOT / "tests/stub_phone.py", self.qemu)
        self.qemu.chmod(0o700)
        self.env = dict(os.environ, QEMU=str(self.qemu), VK_DRIVER_FILES=str(self.home / "lvp_icd.json"),
                        VSOCK_DIR=str(self.home / "sockets"), SMP="2", MEM="128M", GFX="1", CID="3", VSOCK="uds",
                        PATH=f"{self.home}:{os.environ['PATH']}", TMPDIR=tmp.name)
        Path(self.env["VK_DRIVER_FILES"]).write_text("{}")
        (self.vm / "config.plist").write_bytes(plistlib.dumps({
            "romImages": {"avpBooter": "a.bin", "avpSEPBooter": "b.bin"}}))
        for name in ("ecid", "serial", "a.bin", "b.bin", "gfx-res"):
            (self.vm / name).write_text("1")
        (self.golden / "nvram.bin").write_text("original")
        (self.golden / "SEPStorage").write_bytes(b"test")
        (self.golden / "Disk.img").write_bytes(bytes(4096))
        for name in ("Disk.img", "nvram.bin", "SEPStorage"):
            shutil.copyfile(self.golden / name, self.vm / name)
        subprocess.run(["zstd", "-q", "-o", self.golden / "state.zst"], input=b"fake state", check=True)
        subprocess.run([ROOT / "run-vphone.sh", self.vm], cwd=self.home, check=True,
                       env=self.env | {"RECORD_VM": str(self.golden / "how.json")})
        for name in ("Disk.img", "nvram.bin", "SEPStorage"):
            (self.vm / name).unlink()
        self.vm = self.vm.rename(self.home / "imported phone's data")
        self.golden = self.vm / "saves" / "ready"
        self.ipa = self.home / "my app.ipa"
        with zipfile.ZipFile(self.ipa, "w") as z:
            z.writestr("Payload/App.app/Info.plist", plistlib.dumps({
                "CFBundleIdentifier": "org.example.App", "CFBundleExecutable": "App"}))
        self.check = self.home / "checks"
        self.script('vphone wait Welcome\nvphone shot extra.jpg\necho "$VPHONE_INDEX $VPHONE_COUNT $VPHONE_CID"')

    def script(self, text):
        self.check.write_text("#!/bin/bash\nset -eu\n" + text + "\n")
        self.check.chmod(0o700)

    def command(self, *extra, root=ROOT):
        return [root / "vphone", "test", self.ipa, self.check, "--golden", self.golden,
                "--output", self.out, *extra]

    def invoke(self, *extra, **kwargs):
        result = subprocess.run(self.command(*extra, **kwargs), cwd=self.home, env=self.env, timeout=15,
                                text=True, capture_output=True)
        self.assertTrue((self.out / "summary.json").is_file(), result.stderr)
        self.summary = json.loads((self.out / "summary.json").read_bytes())
        return result.returncode

    def assert_clean(self, index=1):
        folder = self.out / str(index)
        vm, cid, pid = next(l.split() for l in (folder / "serial.log").read_text().splitlines()
                            if l.startswith("/"))
        self.assertFalse(Path(vm).exists())
        self.assertFalse(Path("/proc", pid).exists())
        self.assertEqual((self.golden / "Disk.img").read_bytes(), bytes(4096))
        self.assertEqual((self.golden / "nvram.bin").read_text(), "original")
        self.assertFalse(list(self.out.rglob("Disk*")))
        return cid

    def test_inventory(self):
        manifest = subprocess.check_output([ROOT / "vphone", "test", "--golden", self.golden, "--manifest"])
        files = json.loads(manifest)["files"]
        self.assertEqual({f["path"]: f["bytes"] for f in files},
                         {str(p.relative_to(self.vm)): p.stat().st_size
                          for p in self.vm.rglob("*") if p.is_file()})

    def test_parallel_uses_private_phones(self):
        self.script('''vphone wait Welcome
vphone shot extra.jpg
echo "$VPHONE_INDEX $VPHONE_COUNT $VPHONE_CID"
touch ready
for ((i=0;i<50;i++)); do [[ -e ../1/ready && -e ../2/ready ]] && exit 0; sleep .05; done
exit 3''')
        self.env.update(GDB="1234", MEM="8G", SMP="8")
        self.assertEqual(self.invoke("--parallel", "2"), 0, self.summary)
        cids = set()
        for index in (1, 2):
            folder = self.out / str(index)
            cid = self.assert_clean(index)
            cids.add(cid)
            self.assertIn(f"{index} 2 {cid}", (folder / "checks.log").read_text())
            self.assertIn("app log", (folder / "app.log").read_text())
            self.assertFalse(list(folder.rglob("*.ips")))
            for name in ("extra.jpg", "final.jpg"):
                self.assertEqual((folder / name).read_bytes(), f"shot-{cid}".encode())
        self.assertEqual(len(cids), 2)
        self.assertGreater(self.summary["seconds"], 0)

    def test_xtool_builds_once(self):
        xtool = self.home / "xtool"
        xtool.write_text('''#!/bin/bash
set -eu
[[ "$*" == "dev build --ipa" ]]
echo build >> calls
mkdir -p xtool
cp "../my app.ipa" xtool/App.ipa
''')
        xtool.chmod(0o700)
        self.ipa = self.home / "project"
        self.ipa.mkdir()
        self.assertEqual(self.invoke("--parallel", "2"), 0, self.summary)
        self.assertEqual((self.ipa / "calls").read_text(), "build\n")

    def test_failed_check_preserves_artifacts_and_peer(self):
        self.script('if [[ $VPHONE_INDEX == 1 ]]; then exit 7; fi\nvphone shot kept.jpg')
        self.assertNotEqual(self.invoke("--parallel", "2"), 0)
        self.assertEqual([r["exit_code"] for r in self.summary["phones"]], [7, 0])
        self.assertTrue((self.out / "1/final.jpg").exists())
        self.assertTrue((self.out / "2/kept.jpg").exists())
        self.assert_clean(1)
        self.assert_clean(2)

    def test_new_crash_fails_passing_check(self):
        self.env["APP_CRASH"] = "yes"
        self.assertNotEqual(self.invoke(), 0)
        self.assertEqual((self.out / "1/crashes/new.ips").read_bytes(), b"report")
        self.assertFalse((self.out / "1/crashes/old.ips").exists())
        self.assert_clean()

    def test_timeout(self):
        self.script("sleep 60")
        self.assertNotEqual(self.invoke("--timeout", "2"), 0)
        self.assertEqual(self.summary["phones"][0]["exit_code"], 124)
        self.assertTrue((self.out / "1/final.jpg").exists())
        self.assert_clean()

    def test_cancel(self):
        self.script("touch started\nsleep 60")
        with subprocess.Popen(self.command(), env=self.env, cwd=self.home) as p:
            for _ in range(100):
                if (self.out / "1/started").exists() or p.poll() is not None:
                    break
                time.sleep(.05)
            p.send_signal(signal.SIGTERM)
            self.assertNotEqual(p.wait(timeout=5), 0)
        self.assertTrue((self.out / "1/started").exists())
        self.assert_clean()

    def test_rejects_incompatible_state(self):
        path = self.golden / "how.json"
        how = json.loads(path.read_text())
        how["argv"].extend(["-device", "other"])
        path.write_text(json.dumps(how))
        self.assertNotEqual(self.invoke(), 0)
        self.assertIn("machine", self.summary["phones"][0]["error"].lower())
        self.assert_clean()

    def test_runner_archive(self):
        archive = self.home / "bundle.tar.gz"
        subprocess.run([ROOT / "tools/package-runner.sh", archive], cwd=self.home, env=self.env, check=True)
        dest = self.home / "unpacked"
        with tarfile.open(archive) as tar:
            self.assertFalse(any(name.endswith((".img", ".bin", ".ipa", ".zst", "how.json"))
                                 for name in tar.getnames()))
            tar.extractall(dest, filter="data")
        self.qemu.unlink()
        del self.env["QEMU"]
        self.assertEqual(self.invoke(root=dest), 0, self.summary)
        self.assert_clean()


if __name__ == "__main__":
    unittest.main()
