"""Check that tests/run reports every test, and that builds sharing a store make each host once."""

import os
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
SAMPLE = '''
import os
import unittest


class Good(unittest.TestCase):
    def test_passes(self):
        self.assertEqual(os.environ["VPHONE_HOST_STORE"][:1], "/")

    @unittest.skip("not today")
    def test_skips(self):
        pass

    @unittest.expectedFailure
    def test_known_gap(self):
        self.fail()


@unittest.skip("not here")
class Elsewhere(unittest.TestCase):
    def test_a(self):
        pass


class NoSetup(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        raise unittest.SkipTest("nothing to set up")

    def test_b(self):
        pass
'''
FAILURES = '''
import os
import unittest


class Bad(unittest.TestCase):
    def test_fails(self):
        self.fail("a wrong answer")

    def test_subtests(self):
        for i in range(3):
            with self.subTest(i=i):
                self.assertNotEqual(i, 1)


class Broken(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        raise ValueError("no setup")

    def test_never_starts(self):
        pass


class Quits(unittest.TestCase):
    def test_1_passes(self):
        pass

    def test_2_quits(self):
        os._exit(0)

    def test_3_is_lost(self):
        pass


class Stuck(unittest.TestCase):
    def test_hangs(self):
        import time
        time.sleep(600)
'''


class ParallelRun(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "tests").mkdir()
        shutil.copy(ROOT / "tests/run", self.root / "tests/run")

    def run_tests(self, *args, **files):
        for name, text in files.items():
            (self.root / "tests" / f"test_{name}.py").write_text(text)
        env = dict(os.environ, XDG_CACHE_HOME=str(self.root / "cache"), PATH="/usr/bin:/bin")
        log = self.root / "all.log"
        result = subprocess.run([sys.executable, self.root / "tests/run", "tests/test_*.py", "--log", log, *args],
                                env=env, capture_output=True, text=True, timeout=120, check=False)
        return result.returncode, log.read_text()

    def test_every_outcome_of_a_good_run(self):
        status, log = self.run_tests(good=SAMPLE)
        self.assertEqual(status, 0, log)
        self.assertIn("OK (1 expected failure, 1 ok, 3 skipped)", log)
        self.assertIn("Ran 5 tests in", log)
        self.assertIn("skipped: test_good.Good.test_skips: not today", log)
        self.assertIn("skipped: test_good.Elsewhere.test_a: not here", log)
        self.assertRegex(log, r"skipped: test_good.NoSetup.test_b: .*nothing to set up")
        self.assertTrue(log.startswith("commit "))

    def test_failures_crashes_and_lost_tests_fail_the_run(self):
        status, log = self.run_tests("--timeout", "5", good=SAMPLE, bad=FAILURES)
        self.assertEqual(status, 1)
        for line in ("failed: tests/test_bad.py test_bad.Bad.test_fails",
                     "failed: tests/test_bad.py test_bad.Bad.test_subtests",
                     "did not run: tests/test_bad.py test_bad.Broken.test_never_starts",
                     "did not run: tests/test_bad.py test_bad.Quits.test_2_quits",
                     "did not run: tests/test_bad.py test_bad.Quits.test_3_is_lost",
                     "did not run: tests/test_bad.py test_bad.Stuck.test_hangs"):
            self.assertIn(line, log)
        self.assertIn("a wrong answer", log)
        self.assertNotIn("did not run: tests/test_bad.py test_bad.Quits.test_1_passes", log)

    def test_a_file_that_cannot_be_imported_fails(self):
        status, log = self.run_tests(good=SAMPLE, typo="import no_such_module")
        self.assertEqual(status, 1)
        self.assertRegex(log, "error: tests/test_typo.py .*test_typo")

    def test_a_test_that_needs_the_machine_runs_last(self):
        script = self.root / "tests/run"
        script.write_text(script.read_text().replace("ALONE = {", 'ALONE = {\n    "test_good.Good.test_passes",'))
        status, log = self.run_tests(good=SAMPLE)
        self.assertEqual(status, 0, log)
        self.assertIn("Ran 5 tests in", log)
        before, after = log.split("One at a time from here")
        self.assertIn("test_known_gap (", before)
        self.assertNotIn("test_passes (", before)
        self.assertIn("test_passes (", after)

    def test_tests_that_run_alone_exist(self):
        alone = runpy.run_path(str(ROOT / "tests/run"))["ALONE"]
        for name in alone:
            module, _, test = name.split(".")
            source, = [path for folder in ("tests", "swift-host") for path in (ROOT / folder).glob(f"{module}.py")]
            self.assertIn(f"def {test}(self)", source.read_text())


MAKE = '''
import runpy, sys, time
from pathlib import Path
run = runpy.run_path(sys.argv[1])
target = Path(sys.argv[2])
target.parent.mkdir(parents=True)
def make():
    with open(sys.argv[3], "a") as log:
        log.write("made\\n")
    time.sleep(0.5)
    work = target.parent / "work"
    work.mkdir()
    (work / "host.o").write_text("host")
    return work
module = run["make_once"](target, make)
assert (module / "host.o").read_text() == "host"
print(module)
'''


class SharedHosts(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.log = self.root / "log"

    def build(self, cache, store):
        env = {key: value for key, value in os.environ.items() if key != "VPHONE_HOST_STORE"}
        if store:
            env["VPHONE_HOST_STORE"] = str(store)
        path = subprocess.check_output([sys.executable, "-c", MAKE, ROOT / "swift-host/run", self.root / cache / "key", self.log],
                                       cwd=ROOT / "swift-host", env=env, text=True)
        return Path(path.strip())

    def test_caches_at_the_same_time_share_one(self):
        with ThreadPoolExecutor(4) as pool:
            modules = list(pool.map(lambda name: self.build(name, self.root / "store"), "abcd"))
        self.assertEqual(self.log.read_text(), "made\n")
        self.assertEqual(set(modules), {self.root / "store/key"})
        self.assertFalse(any((self.root / name / "key").is_symlink() for name in "abcd"))

    def test_without_a_store_each_cache_has_its_own(self):
        self.build("a", None)
        self.build("b", None)
        self.assertEqual(self.log.read_text(), "made\nmade\n")
        self.assertFalse((self.root / "a/key").is_symlink())

    @unittest.skipUnless(shutil.which("swiftc"), "needs Swift")
    def test_incremental_links_never_write_their_library_lists_in_the_store(self):
        store = self.root / "modules"
        examples = ROOT / "swift-host/examples"

        def check(name):
            work = self.root / name
            work.mkdir()
            source = work / "Imports.swift"
            source.write_text(f"import {name}\n")
            subprocess.run([ROOT / "swift-host/run", examples / "Market.swift", source, "--checks",
                            examples / "market.json", "--output", work / "out"], check=True, stdout=subprocess.PIPE,
                           env=dict(os.environ, XDG_CACHE_HOME=str(work), VPHONE_HOST_STORE=str(store)))

        with ThreadPoolExecutor(2) as pool:
            list(pool.map(check, ("Foundation", "Glibc")))
        self.assertEqual(len(list(store.glob("*/Batch.o"))), 1)
        self.assertEqual(list(store.rglob("*.autolink")), [])

    def test_failed_builds_and_deleted_stores_are_made_again(self):
        sys.path.insert(0, str(ROOT / "swift-host"))
        self.addCleanup(sys.path.remove, str(ROOT / "swift-host"))
        make_once = runpy.run_path(str(ROOT / "swift-host/run"))["make_once"]
        target, store = self.root / "a/key", self.root / "store"
        target.parent.mkdir()

        def fail():
            raise ValueError("does not compile")

        def make():
            work = self.root / "work"
            work.mkdir()
            return work

        with patch.dict(os.environ, VPHONE_HOST_STORE=str(store)):
            with self.assertRaises(ValueError):
                make_once(target, fail)
            self.assertFalse(target.is_symlink())
            make_once(target, make)
            self.assertTrue((store / "key").is_dir())
            shutil.rmtree(store)
            self.assertTrue(make_once(target, make).is_dir())


if __name__ == "__main__":
    unittest.main()
