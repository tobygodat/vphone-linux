import struct
import subprocess
import tempfile
from pathlib import Path

START = b"c0000000000006b1\n"
COMPUTE = b"c839ad5cae29bbb6\n"
CHECKOUT = b"checkout: 6/6 passed\n"


def expect(args, output, code=0, stdin=b"", diagnostic=b""):
    result = subprocess.run(args, input=stdin, capture_output=True, timeout=20)
    if (result.returncode != code or result.stdout != output
            or (diagnostic not in result.stderr if diagnostic else result.stderr)):
        raise RuntimeError(f"unexpected result: {result!r}")


def check_images():
    original = Path("build/start").read_bytes()
    offsets = {}
    pos = 32
    for _ in range(struct.unpack_from("<I", original, 16)[0]):
        cmd, size = struct.unpack_from("<II", original, pos)
        offsets[cmd] = pos
        pos += size
    entry = offsets[0x80000028] + 8
    cases = [
        (4, 0, b"freestanding"),
        (8, 2, b"freestanding"),
        (36, 0, b"freestanding"),
        (offsets[0x2C] + 16, 1, b"freestanding"),
        (offsets[0x80000022] + 20, 8, b"freestanding"),
        (offsets[0x1B], 0xC, b"unsupported load command"),
        (entry, len(original), b"freestanding"),
    ]
    with tempfile.TemporaryDirectory() as directory:
        path = Path(directory) / "invalid"
        for offset, replacement, message in cases:
            image = bytearray(original)
            struct.pack_into("<I", image, offset, replacement)
            path.write_bytes(image)
            expect(["build/runner", path], b"", 125, diagnostic=message)
        for length in (0, 31, pos, len(original) - 1):
            path.write_bytes(original[:length])
            expect(["build/runner", path], b"", 125, diagnostic=b"freestanding")


def main():
    for name, output in (("start", START), ("compute", COMPUTE), ("hold", START)):
        expect(["build/runner", f"build/{name}"], output, stdin=b"x")
        expect(["qemu-aarch64", f"build/{name}.elf"], output, stdin=b"x")
    expect(["build/runner", "--fork", "8", "build/start"], START * 8)
    expect(["build/runner", "build/hold"], START, 70)
    expect(["build/runner", "--fork", "2", "build/hold"], START * 2, 70, b"x")
    expect(["build/runner", "--fork", "0", "build/start"], b"", 125, diagnostic=b"1..32")
    check_images()
    print("Verified guest results, error exits, fanout and loader rejections")


if __name__ == "__main__":
    main()
