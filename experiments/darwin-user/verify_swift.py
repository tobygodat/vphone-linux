import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from verify import CHECKOUT, expect


def check_checkout(root):
    work = root / "fixture"
    (work / "build").mkdir(parents=True)
    for path in ("Checkout.swift", "Checks.swift", "main.swift", "guest.S", "runner.c",
                 "Makefile", "run-native", "run-checkout"):
        shutil.copy(path, work)
    for name in ("runner", "checkout", "native"):
        for suffix in ("", ".sha256"):
            shutil.copy(Path("build") / (name + suffix), work / "build")
    script = work / "run-checkout"
    expect([script], CHECKOUT)
    expect([work / "run-native"], CHECKOUT)
    source = work / "Checkout.swift"
    source.write_text(source.read_text().replace(">= 5000", "> 5000"))
    os.utime(source, (1, 1))
    expect([script], b"", 2, diagnostic=b"rebuild")
    expect([work / "run-native"], b"", 2, diagnostic=b"rebuild")
    env = os.environ.copy()
    env.pop("MAKEFLAGS", None)
    subprocess.run(["make", "-s", "build/checkout", "build/native"], cwd=work, env=env, check=True)
    expect([script], b"", 3)
    expect([work / "run-native"], b"checkout: case 3 failed\n", 3)


def check_compare(root):
    rule = root / "My Rule.swift"
    rule.write_text("func evaluate(_ n: UInt32) -> UInt32 { n }\n")
    expect(["./compare", rule, "0=0", "4294967295=4294967295"],
           b"PASS input=0 expected=0 native=0 arm64=0\n"
           b"PASS input=4294967295 expected=4294967295 native=4294967295 arm64=4294967295\n")
    rule.write_text("func evaluate(_ n: UInt32) -> UInt32 { n + 1 }\n")
    os.utime(rule, (1, 1))
    expect(["./compare", rule, "2=2"], b"FAIL input=2 expected=2 native=3 arm64=3\n", 1)
    rule.write_text("func evaluate(_ n: UInt32) -> UInt32 {\n"
                    "#if os(iOS)\nreturn n + 1\n#else\nreturn n\n#endif\n}\n")
    expect(["./compare", rule, "3=3"], b"FAIL input=3 expected=3 native=3 arm64=4\n", 1)
    rule.write_text("import Foundation\nfunc evaluate(_ n: UInt32) -> UInt32 { n }\n")
    expect(["./compare", rule, "2=2"], b"", 2, diagnostic=b"Foundation")
    expect(["./compare", rule], b"", 2, diagnostic=b"INPUT=EXPECTED")
    for bad in ("1", "-1=0", "2=", "0=1.1", "4294967296=1", "0=4294967296"):
        expect(["./compare", rule, bad], b"", 2, diagnostic=b"INPUT=EXPECTED")


with tempfile.TemporaryDirectory() as temp:
    check_checkout(Path(temp))
    check_compare(Path(temp))
print("Verified source changes, comparison results, invalid inputs and import errors")
